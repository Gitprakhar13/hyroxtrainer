"""Activity feedback loop, pure logic (architecture doc, "Activity tracking
and feedback into plans"; plan rules doc, "Adjustment rules").

Turns tracked training into one AthleteState per day, then runs the
adjustment rules over it. Every rule produces a *suggestion*; nothing is
applied until the athlete accepts it (Prakhar, 2026-11-28).

Plan changes happen at three speeds:
  today   - W1 readiness swap
  week    - S1, S2, A2, P1, W2 on the next days or next week
  program - PC-risk, PC-build, PC-stall and A1 rebuild the weeks ahead

All thresholds live in FeedbackConfig and are [Guess] values for coach review.
The database module (feedback_db.py) loads the inputs and stores the outputs;
this module has no I/O so it is easy to test.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field, fields, replace
from datetime import date, timedelta
from math import exp, log
from statistics import mean, stdev

from .model import HARD_RUN_TYPES

STATE_VERSION = "feedback-0.3.0"
RUN_TYPES = {"easy_run", "long_run", "intervals", "tempo"}
# Safety rules that always get through the weekly cap: pain and today's
# readiness (they expire within a day or a week anyway).
BUDGET_EXEMPT = {"S1", "W1", "W3"}
# Sessions a pain flag or a red readiness day swaps out (high impact or hard).
HIGH_IMPACT_TYPES = RUN_TYPES | HARD_RUN_TYPES | {"station_skill"}


@dataclass(frozen=True)
class FeedbackConfig:
    """Thresholds for state and rules. [Guess] values; a coach reviews them
    before public release. Overridden by the newest engine.rule_config row."""
    version: str = "feedback-rules-2026-12-25"
    # Recovery: each body sign is compared with the athlete's own normal
    # range over the last 60 days, and only counts once there are 14 nights.
    baseline_days: int = 60
    baseline_min_days: int = 14
    # Normal is within this many standard deviations of the usual value.
    normal_sd: float = 1.0
    # HRV jumps about from night to night, so its 7-day average is checked
    # too, against a narrower band (Plews 2013; Buchheit 2014).
    trend_days: int = 7
    trend_min_days: int = 3
    trend_sd: float = 0.5
    # Someone very steady still gets a band this wide [Guess].
    hrv_min_sd_log: float = 0.05
    rhr_min_sd_bpm: float = 2.0
    sleep_min_sd_minutes: float = 60.0
    # A night under this much sleep is off whatever is usual.
    short_sleep_minutes: int = 360
    # This many signs off on the same morning make a low-recovery day. One
    # alone is often noise.
    signs_off_for_low: int = 2
    # W3: a low day (amber) eases today's hard session: shorter, and
    # capped at this effort [Guess].
    amber_scale_factor: float = 0.8
    amber_rpe_cap: int = 6
    # S2: average RPE this far above target in both of the last 2 weeks,
    # or this many low-recovery days in the last 7.
    rpe_over_target: float = 1.5
    low_recovery_days_week: int = 3
    deload_factor: float = 0.6
    # PC-risk: a week this far above the 4-week average, pain flags or
    # low-recovery days over 14 days make the program change to a lower load.
    # The ratio marks a big jump in training; it does not predict injury
    # (Impellizzeri 2020), so the wording never says it does.
    risk_load_ratio: float = 1.3
    risk_pain_flags_14d: int = 2
    risk_low_recovery_days_14d: int = 8
    risk_volume_factor: float = 0.85
    # A1: adherence below this over 2 weeks drops a training day.
    adherence_low: float = 0.7
    min_planned_for_adherence: int = 4
    # A2: same session type missed this many times in a row.
    skip_streak: int = 3
    skip_shorten_factor: float = 0.7
    # P1: RPE this far below target and nearly all sessions done.
    rpe_under_target: float = 1.5
    adherence_full: float = 0.95
    # W2: device / logged load this much above the plan for the week.
    over_plan_ratio: float = 1.2
    # Endurance trend: speed per heartbeat on runs, last 2 weeks vs the 2 before.
    endurance_min_runs: int = 2
    endurance_building_pct: float = 3.0
    endurance_stalling_pct: float = 1.0
    # PC-build: endurance building, sessions feel easy, good adherence.
    build_rpe_under: float = 1.0
    build_adherence: float = 0.85
    # PC-stall: no aerobic gain with good adherence.
    stall_adherence: float = 0.8
    # At most this many new suggestions in 7 days (S1 is exempt).
    max_per_week: int = 2

    @classmethod
    def from_thresholds(cls, thresholds: dict, version: str) -> "FeedbackConfig":
        known = {f.name for f in fields(cls)}
        return replace(cls(), version=version, **{k: v for k, v in thresholds.items() if k in known})


DEFAULT_FEEDBACK = FeedbackConfig()


# --- Inputs -----------------------------------------------------------------

@dataclass(frozen=True)
class LogRow:
    day: date
    status: str  # completed | partial | skipped
    minutes: int | None
    rpe: int | None
    avg_hr: int | None = None
    distance_m: int | None = None
    pain_flag: bool = False
    session_id: str | None = None
    session_type: str | None = None  # the planned session's type, if matched
    target_rpe: int | None = None
    kind: str | None = None  # run | strength | stations | recovery | rest | other


@dataclass(frozen=True)
class PlannedRow:
    id: str
    day: date
    type: str
    target_minutes: int
    target_rpe: int | None
    is_key: bool = False
    in_taper: bool = False
    done: bool = False  # a completed or partial log points at it


@dataclass(frozen=True)
class DayMetrics:
    day: date
    resting_hr: float | None = None
    hrv_ms: float | None = None
    sleep_minutes: int | None = None


# --- State ------------------------------------------------------------------

@dataclass(frozen=True)
class AthleteState:
    day: date
    acute_load: int
    chronic_load: int
    load_ratio: float | None
    planned_load_7d: int | None
    readiness: str | None  # green | amber | red
    hrv_vs_baseline_pct: float | None
    rhr_vs_baseline_bpm: float | None
    low_recovery_days_14d: int
    low_recovery_days_7d: int
    adherence_2w: float | None
    adherence_4w: float | None
    planned_2w: int
    rpe_delta_wk1: float | None
    rpe_delta_wk2: float | None
    endurance_trend: str | None  # building | steady | stalling
    endurance_change_pct: float | None
    pain_flags_14d: int
    pain_flag_recent: bool  # in the last 2 days
    sleep_minutes_today: int | None = None  # last night, for the reason text
    signs_off: tuple[str, ...] = ()  # today's signs outside the normal range: hrv, resting_hr, sleep
    computed_with: str = STATE_VERSION

    def to_dict(self) -> dict:
        d = asdict(self)
        d["day"] = self.day.isoformat()
        return d


def log_load(log: LogRow) -> int:
    """Session load = minutes x RPE. A log without RPE counts the planned
    target, else a moderate 5 [Guess]."""
    if log.status == "skipped" or not log.minutes:
        return 0
    rpe = log.rpe or log.target_rpe or 5
    return log.minutes * rpe


def _between(d: date, start: date, end: date) -> bool:
    """start inclusive, end exclusive."""
    return start <= d < end


@dataclass(frozen=True)
class Recovery:
    """One morning's body signs against the athlete's own normal range."""
    judged: tuple[str, ...]  # signs with a reading and enough history
    off: tuple[str, ...]
    hrv_pct: float | None
    rhr_delta: float | None

    def is_low(self, cfg: FeedbackConfig) -> bool | None:
        """None until there are enough signs for the rule to fire at all."""
        if len(self.judged) < cfg.signs_off_for_low:
            return None
        return len(self.off) >= cfg.signs_off_for_low


def recovery(m: DayMetrics, history: list[DayMetrics], cfg: FeedbackConfig = DEFAULT_FEEDBACK) -> Recovery:
    """The rule the phone uses too (FitnessMath.recovery); change both."""
    before = [h for h in history if _between(h.day, m.day - timedelta(days=cfg.baseline_days), m.day)]
    judged: list[str] = []
    off: list[str] = []
    hrv_pct = rhr_delta = None

    # HRV is skewed, so its range is worked out on the log scale.
    hrvs = [log(h.hrv_ms) for h in before if h.hrv_ms]
    if m.hrv_ms and len(hrvs) >= cfg.baseline_min_days:
        usual, sd = mean(hrvs), max(stdev(hrvs), cfg.hrv_min_sd_log)
        hrv_pct = round((m.hrv_ms / exp(usual) - 1) * 100, 1)
        judged.append("hrv")
        week = [log(h.hrv_ms) for h in [*before, m]
                if h.hrv_ms and h.day > m.day - timedelta(days=cfg.trend_days)]
        trend_low = len(week) >= cfg.trend_min_days and mean(week) < usual - cfg.trend_sd * sd
        if log(m.hrv_ms) < usual - cfg.normal_sd * sd or trend_low:
            off.append("hrv")

    rhrs = [h.resting_hr for h in before if h.resting_hr]
    if m.resting_hr and len(rhrs) >= cfg.baseline_min_days:
        usual, sd = mean(rhrs), max(stdev(rhrs), cfg.rhr_min_sd_bpm)
        rhr_delta = round(m.resting_hr - usual, 1)
        judged.append("resting_hr")
        if m.resting_hr > usual + cfg.normal_sd * sd:
            off.append("resting_hr")

    # A short night is off from the first one; against the usual once known.
    if m.sleep_minutes is not None:
        nights = [h.sleep_minutes for h in before if h.sleep_minutes]
        floor = float(cfg.short_sleep_minutes)
        if len(nights) >= cfg.baseline_min_days:
            floor = max(floor, mean(nights) - cfg.normal_sd * max(stdev(nights), cfg.sleep_min_sd_minutes))
        judged.append("sleep")
        if m.sleep_minutes < floor:
            off.append("sleep")
    return Recovery(tuple(judged), tuple(off), hrv_pct, rhr_delta)


def _efficiency(log: LogRow) -> float | None:
    """Metres per minute per heartbeat: rises as aerobic fitness builds."""
    is_run = log.kind == "run" or (log.session_type in RUN_TYPES)
    if not is_run or log.status == "skipped" or not (log.minutes and log.distance_m and log.avg_hr):
        return None
    return (log.distance_m / log.minutes) / log.avg_hr


def compute_state(today: date, logs: list[LogRow], planned: list[PlannedRow],
                  metrics: list[DayMetrics], cfg: FeedbackConfig = DEFAULT_FEEDBACK) -> AthleteState:
    tomorrow = today + timedelta(days=1)

    # Fatigue.
    acute = sum(log_load(l) for l in logs if _between(l.day, today - timedelta(days=6), tomorrow))
    chronic_total = sum(log_load(l) for l in logs if _between(l.day, today - timedelta(days=27), tomorrow))
    chronic = round(chronic_total / 4)
    # A new athlete's first weeks look like a jump against an empty month.
    first = min((l.day for l in logs if log_load(l)), default=None)
    settled = first is not None and first <= today - timedelta(days=21)
    ratio = round(acute / chronic, 2) if chronic > 0 and settled else None
    planned_7d = sum(p.target_minutes * (p.target_rpe or 0) for p in planned
                     if _between(p.day, today - timedelta(days=6), tomorrow)) or None

    # Readiness and recovery history.
    by_day = sorted(metrics, key=lambda m: m.day)
    lows: dict[date, bool] = {}
    hrv_pct = rhr_delta = None
    signs_off: tuple[str, ...] = ()
    sleep_today = next((m.sleep_minutes for m in by_day if m.day == today), None)
    for m in by_day:
        if m.day > today:
            continue
        r = recovery(m, by_day, cfg)
        low = r.is_low(cfg)
        if low is not None:
            lows[m.day] = low
        if m.day == today:
            hrv_pct, rhr_delta, signs_off = r.hrv_pct, r.rhr_delta, r.off
    readiness = None
    if today in lows:
        yesterday_low = lows.get(today - timedelta(days=1), False)
        readiness = "red" if lows[today] and yesterday_low else "amber" if lows[today] else "green"
    low_14 = sum(1 for d, low in lows.items() if low and d > today - timedelta(days=14))
    low_7 = sum(1 for d, low in lows.items() if low and d > today - timedelta(days=7))

    # Adherence over past non-rest sessions (today counts once it's logged).
    def adherence(days: int):
        window = [p for p in planned if p.type != "rest"
                  and (_between(p.day, today - timedelta(days=days), today) or (p.day == today and p.done))]
        if not window:
            return None, 0
        return round(sum(p.done for p in window) / len(window), 2), len(window)

    adh_2w, planned_2w = adherence(14)
    adh_4w, _ = adherence(28)

    # Effort against target, per week.
    def rpe_delta(start: date, end: date):
        ds = [l.rpe - l.target_rpe for l in logs
              if _between(l.day, start, end) and l.rpe and l.target_rpe and l.status != "skipped"]
        return round(mean(ds), 1) if ds else None

    wk1 = rpe_delta(today - timedelta(days=6), tomorrow)
    wk2 = rpe_delta(today - timedelta(days=13), today - timedelta(days=6))

    # Endurance trend.
    recent = [e for l in logs if _between(l.day, today - timedelta(days=13), tomorrow)
              if (e := _efficiency(l)) is not None]
    prior = [e for l in logs if _between(l.day, today - timedelta(days=27), today - timedelta(days=13))
             if (e := _efficiency(l)) is not None]
    trend = change = None
    if len(recent) >= cfg.endurance_min_runs and len(prior) >= cfg.endurance_min_runs:
        change = round((mean(recent) / mean(prior) - 1) * 100, 1)
        trend = ("building" if change >= cfg.endurance_building_pct
                 else "stalling" if change <= cfg.endurance_stalling_pct else "steady")

    pain_14 = sum(1 for l in logs if l.pain_flag and l.day > today - timedelta(days=14) and l.day <= today)
    pain_recent = any(l.pain_flag for l in logs if today - timedelta(days=1) <= l.day <= today)

    return AthleteState(today, acute, chronic, ratio, planned_7d, readiness, hrv_pct, rhr_delta,
                        low_14, low_7, adh_2w, adh_4w, planned_2w, wk1, wk2, trend, change,
                        pain_14, pain_recent, sleep_today, signs_off)


# --- Rules ------------------------------------------------------------------

@dataclass
class Draft:
    """A suggestion before it is stored."""
    rule_id: str
    group: str  # safety | goal | adherence | progress
    scope: str  # today | week | program
    title: str
    reason: str
    change: dict
    affects_from: date
    affects_to: date | None
    affects_sessions: int
    expires_in_days: int
    evidence: dict = field(default_factory=dict)


@dataclass(frozen=True)
class PlanContext:
    """What the rules need to know about the active plan."""
    tier: str  # finisher | racer
    max_weekly_increase: float  # the tier's S3 cap
    days_per_week: int
    can_regenerate: bool  # the plan has its original request stored
    taper_start: date | None
    upcoming: tuple[PlannedRow, ...]  # planned, not done, from today on
    history: tuple[PlannedRow, ...] = ()  # past planned sessions, for A2


def next_monday(d: date) -> date:
    return d + timedelta(days=7 - d.weekday())


def _ids(rows) -> list[str]:
    return [r.id for r in rows]


def _ease_change(rows, factor: float, rpe_cap: int) -> dict:
    return {"op": "scale", "factor": factor, "rpe_cap": rpe_cap, "session_ids": _ids(rows)}


def _scale_change(rows, factor: float) -> dict:
    return {"op": "scale", "factor": round(factor, 2), "session_ids": _ids(rows)}


def _program_change(from_date: date, **adjust) -> dict:
    return {"op": "regenerate", "from_date": from_date.isoformat(), **adjust}


def _off_words(state: AthleteState) -> str:
    """The signs that are off today, in words for the athlete: " (resting
    heart rate 8 beats a minute above your usual, 5 hours 10 minutes of sleep)"."""
    words = []
    if "hrv" in state.signs_off and state.hrv_vs_baseline_pct is not None:
        pct = round(state.hrv_vs_baseline_pct)
        words.append(f"heart rate variability {-pct}% below your usual" if pct < 0
                     else "heart rate variability lower than usual this week")
    if "resting_hr" in state.signs_off and state.rhr_vs_baseline_bpm is not None:
        words.append(f"resting heart rate {state.rhr_vs_baseline_bpm:.0f} beats a minute above your usual")
    if "sleep" in state.signs_off and state.sleep_minutes_today is not None:
        hours, minutes = divmod(state.sleep_minutes_today, 60)
        words.append(f"{hours} hours{f' {minutes} minutes' if minutes else ''} of sleep")
    return f" ({', '.join(words)})" if words else ""


def _pct(x: float) -> str:
    return f"{abs(round(x * 100))}%"


def evaluate(state: AthleteState, trigger: str, plan: PlanContext,
             open_rules: set[str] = frozenset(), created_last_7d: int = 0,
             cfg: FeedbackConfig = DEFAULT_FEEDBACK) -> list[Draft]:
    """Run the rules in the order Safety, Goal, Adherence, Progress and return
    the suggestions to store. At most cfg.max_per_week new ones in 7 days,
    except S1, W1 and W3. Only S1 may touch the taper. trigger: log | daily | weekly."""
    today = state.day
    tomorrow = today + timedelta(days=1)
    monday = next_monday(today)
    week_after = monday + timedelta(days=7)
    taper = plan.taper_start

    def not_taper(rows):
        return [r for r in rows if not r.in_taper]

    def upcoming(start: date, end: date, types=None, include_taper=False):
        rows = [r for r in plan.upcoming if _between(r.day, start, end) and r.type != "rest" and not r.done]
        if types is not None:
            rows = [r for r in rows if r.type in types]
        return rows if include_taper else not_taper(rows)

    program_ok = plan.can_regenerate and (taper is None or monday < taper)
    drafts: list[Draft] = []
    weekly = trigger == "weekly"

    # --- Safety ---
    # S1: pain or injury flag -> low-impact swaps for 7 days. Overrides all.
    if state.pain_flag_recent:
        rows = upcoming(today, today + timedelta(days=7), HIGH_IMPACT_TYPES, include_taper=True)
        if rows:
            drafts.append(Draft(
                "S1", "safety", "week", "Go low impact for a week",
                "You reported pain, so high-impact sessions for the next 7 days become bike, row or "
                "mobility. If it persists, see a physio or doctor.",
                {"op": "swap", "to": "recovery", "session_ids": _ids(rows)},
                rows[0].day, rows[-1].day, len(rows), 7,
                {"pain_flags_14d": state.pain_flags_14d}))

    # W1: red readiness two days running -> swap today's hard session.
    if state.readiness == "red":
        rows = [r for r in upcoming(today, tomorrow)
                if r.type in HARD_RUN_TYPES or (r.target_rpe or 0) >= 7]
        if rows:
            drafts.append(Draft(
                "W1", "safety", "today", "Take it easy today",
                f"Your recovery has been low two days in a row{_off_words(state)}, so swap today's hard session "
                "for easy work or rest.",
                {"op": "swap", "to": "recovery", "session_ids": _ids(rows)},
                today, today, len(rows), 1,
                {"hrv_vs_baseline_pct": state.hrv_vs_baseline_pct,
                 "rhr_vs_baseline_bpm": state.rhr_vs_baseline_bpm}))

    # W3: a low day (amber) -> ease today's hard session: shorter and
    # easier, the structure kept. Red (two days running) swaps it (W1).
    if state.readiness == "amber":
        rows = [r for r in upcoming(today, tomorrow)
                if r.type in HARD_RUN_TYPES or (r.target_rpe or 0) > cfg.amber_rpe_cap]
        if rows:
            drafts.append(Draft(
                "W3", "safety", "today", "Ease today's session",
                f"Your recovery is lower than usual today{_off_words(state)}, so keep the session but make it "
                f"{_pct(1 - cfg.amber_scale_factor)} shorter and no harder than effort {cfg.amber_rpe_cap} out of 10.",
                _ease_change(rows, cfg.amber_scale_factor, cfg.amber_rpe_cap),
                today, rows[-1].day, len(rows), 1,
                {"hrv_vs_baseline_pct": state.hrv_vs_baseline_pct,
                 "rhr_vs_baseline_bpm": state.rhr_vs_baseline_bpm,
                 "sleep_minutes": state.sleep_minutes_today}))

    if weekly:
        # S2: sessions feel too hard or recovery keeps dipping -> deload week.
        too_hard = (state.rpe_delta_wk1 is not None and state.rpe_delta_wk2 is not None
                    and state.rpe_delta_wk1 >= cfg.rpe_over_target and state.rpe_delta_wk2 >= cfg.rpe_over_target)
        dipping = state.low_recovery_days_7d >= cfg.low_recovery_days_week
        if too_hard or dipping:
            rows = upcoming(tomorrow, tomorrow + timedelta(days=7))
            if rows:
                why = ("sessions have felt harder than planned for 2 weeks" if too_hard
                       else f"your recovery was low on {state.low_recovery_days_7d} days this week")
                drafts.append(Draft(
                    "S2", "safety", "week", "Take a lighter week",
                    f"Because {why}, cut the next 7 days by {_pct(1 - cfg.deload_factor)} and keep the intensity.",
                    _scale_change(rows, cfg.deload_factor), rows[0].day, rows[-1].day, len(rows), 7,
                    {"rpe_delta_wk1": state.rpe_delta_wk1, "rpe_delta_wk2": state.rpe_delta_wk2,
                     "low_recovery_days_7d": state.low_recovery_days_7d}))

        # PC-risk: a big jump in training, pain or low recovery -> rebuild the weeks ahead at a lower load.
        risk = []
        if state.load_ratio is not None and state.load_ratio > cfg.risk_load_ratio:
            risk.append(f"this week's training is {state.load_ratio:.1f} times your 4-week average, a big jump")
        if state.pain_flags_14d >= cfg.risk_pain_flags_14d:
            risk.append(f"you flagged pain {state.pain_flags_14d} times in 2 weeks")
        if state.low_recovery_days_14d >= cfg.risk_low_recovery_days_14d:
            risk.append(f"recovery was low on {state.low_recovery_days_14d} of the last 14 days")
        if risk and program_ok:
            drafts.append(Draft(
                "PC-risk", "safety", "program", "Take on a little less",
                f"{risk[0][0].upper()}{risk[0][1:]}, so rebuild the weeks ahead "
                f"{_pct(1 - cfg.risk_volume_factor)} lighter.",
                _program_change(monday, volume_factor=cfg.risk_volume_factor),
                monday, taper, 0, 7,
                {"load_ratio": state.load_ratio, "pain_flags_14d": state.pain_flags_14d,
                 "low_recovery_days_14d": state.low_recovery_days_14d}))

        # --- Adherence ---
        # A1: under 70% done for 2 weeks -> one fewer training day.
        if (state.adherence_2w is not None and state.planned_2w >= cfg.min_planned_for_adherence
                and state.adherence_2w < cfg.adherence_low and plan.days_per_week > 3 and program_ok):
            days = plan.days_per_week - 1
            drafts.append(Draft(
                "A1", "adherence", "program", f"Train {days} days a week",
                f"You've done {_pct(state.adherence_2w)} of sessions for 2 weeks; a {days}-day week keeps "
                "the long run, intervals and race-format work.",
                _program_change(monday, days_per_week=days), monday, taper, 0, 7,
                {"adherence_2w": state.adherence_2w, "planned_2w": state.planned_2w}))

    # A2: the same session type missed 3 times in a row -> shorter version.
    by_type: dict[str, list[PlannedRow]] = {}
    for r in sorted(plan.history, key=lambda r: r.day):
        if r.type != "rest" and r.day < today:
            by_type.setdefault(r.type, []).append(r)
    for typ, rows in by_type.items():
        streak = rows[-cfg.skip_streak:]
        if len(streak) == cfg.skip_streak and not any(r.done for r in streak):
            nxt = upcoming(today, today + timedelta(days=14), {typ})[:1]
            if nxt:
                drafts.append(Draft(
                    "A2", "adherence", "week", "Make it shorter?",
                    f"You've missed the last {cfg.skip_streak} of these sessions. A shorter version may fit "
                    "better; tell us why if something else is in the way.",
                    _scale_change(nxt, cfg.skip_shorten_factor), nxt[0].day, nxt[0].day, 1, 7,
                    {"session_type": typ, "missed_in_a_row": cfg.skip_streak}))
                break

    if weekly:
        # --- Progress ---
        cap = plan.max_weekly_increase
        easy = (state.rpe_delta_wk1 is not None and state.rpe_delta_wk2 is not None)
        # PC-build: endurance building faster than planned -> rebuild with more load.
        if (state.endurance_trend == "building" and easy
                and state.rpe_delta_wk1 <= -cfg.build_rpe_under and state.rpe_delta_wk2 <= -cfg.build_rpe_under
                and (state.adherence_4w or 0) >= cfg.build_adherence and program_ok):
            drafts.append(Draft(
                "PC-build", "progress", "program", "Your engine is ahead of plan",
                f"Your pace at the same heart rate improved {state.endurance_change_pct:.0f}% and sessions "
                f"feel easy, so build the weeks ahead {_pct(cap)} bigger.",
                _program_change(monday, volume_factor=round(1 + cap, 2)), monday, taper, 0, 7,
                {"endurance_change_pct": state.endurance_change_pct, "rpe_delta_wk1": state.rpe_delta_wk1,
                 "rpe_delta_wk2": state.rpe_delta_wk2, "adherence_4w": state.adherence_4w}))
        # P1: everything done and it feels easy -> raise next week.
        elif (easy and state.rpe_delta_wk1 <= -cfg.rpe_under_target and state.rpe_delta_wk2 <= -cfg.rpe_under_target
              and (state.adherence_2w or 0) >= cfg.adherence_full):
            rows = upcoming(monday, week_after)
            if rows:
                drafts.append(Draft(
                    "P1", "progress", "week", "Ready for a bit more",
                    f"You've done every session and they've felt easier than planned for 2 weeks, so add "
                    f"{_pct(cap)} next week.",
                    _scale_change(rows, 1 + cap), rows[0].day, rows[-1].day, len(rows), 7,
                    {"rpe_delta_wk1": state.rpe_delta_wk1, "rpe_delta_wk2": state.rpe_delta_wk2,
                     "adherence_2w": state.adherence_2w}))

        # PC-stall: no aerobic gain over 4 weeks with good adherence.
        if state.endurance_trend == "stalling" and (state.adherence_4w or 0) >= cfg.stall_adherence and program_ok:
            if plan.days_per_week < 6:
                adjust = {"days_per_week": plan.days_per_week + 1}
                what = f"add a training day ({plan.days_per_week + 1} a week) for more easy aerobic work"
            else:
                adjust = {"volume_factor": 1.05}
                what = "add 5% more easy volume"
            drafts.append(Draft(
                "PC-stall", "progress", "program", "Shake up your endurance work",
                f"Your pace at the same heart rate hasn't improved in 4 weeks despite steady training, so {what}.",
                _program_change(monday, **adjust), monday, taper, 0, 7,
                {"endurance_change_pct": state.endurance_change_pct, "adherence_4w": state.adherence_4w}))

        # W2: device and logged load well over plan -> trim next week back.
        if state.planned_load_7d and state.acute_load > cfg.over_plan_ratio * state.planned_load_7d:
            factor = max(0.8, round(state.planned_load_7d / state.acute_load, 2))
            rows = upcoming(monday, week_after)
            if rows:
                drafts.append(Draft(
                    "W2", "progress", "week", "Ease off next week",
                    f"You did {state.acute_load / state.planned_load_7d - 1:.0%} more than planned this week, "
                    f"so trim next week by {_pct(1 - factor)} to stay on track.",
                    _scale_change(rows, factor), rows[0].day, rows[-1].day, len(rows), 7,
                    {"acute_load": state.acute_load, "planned_load_7d": state.planned_load_7d}))

    # One open suggestion per rule; at most max_per_week new ones (S1 exempt).
    out: list[Draft] = []
    budget = cfg.max_per_week - created_last_7d
    for d in drafts:
        if d.rule_id in open_rules or any(o.rule_id == d.rule_id for o in out):
            continue
        if d.rule_id not in BUDGET_EXEMPT:
            if budget <= 0:
                continue
            budget -= 1
        out.append(d)
    return out
