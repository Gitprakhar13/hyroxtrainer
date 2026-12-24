"""What the AI coach sees about an athlete beyond the intake: recent
training (logged sessions, adherence, effort, pain) and, with the health
sync consent, daily health summaries (Prakhar 2026-11-28: preferences,
progress and health statistics must reach the coach).

Summaries only: no raw samples, and nothing that identifies the person
(no name, email, account or device ids)."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date, timedelta
from decimal import Decimal
from statistics import mean

from .feedback import AthleteState, LogRow


@dataclass(frozen=True)
class HealthDay:
    day: date
    resting_hr: float | None = None
    hrv_ms: float | None = None
    sleep_minutes: int | None = None
    vo2max: float | None = None
    active_energy_kcal: int | None = None


def _avg(xs) -> float | None:
    xs = [x for x in xs if x is not None]
    return round(mean(xs), 1) if xs else None


def training_summary(today: date, logs: list[LogRow], days: int = 28) -> dict | None:
    recent = [l for l in logs if today - timedelta(days=days) <= l.day <= today]
    if not recent:
        return None
    done = [l for l in recent if l.status in ("completed", "partial")]
    by_kind: dict[str, int] = {}
    for l in done:
        by_kind[l.kind or "other"] = by_kind.get(l.kind or "other", 0) + (l.minutes or 0)
    runs = [l for l in done if (l.kind == "run")]
    rpe_gap = [l.rpe - l.target_rpe for l in done if l.rpe is not None and l.target_rpe is not None]
    return {
        "period_days": days,
        "sessions_completed": sum(l.status == "completed" for l in recent),
        "sessions_partial": sum(l.status == "partial" for l in recent),
        "sessions_skipped": sum(l.status == "skipped" for l in recent),
        "minutes_by_kind": by_kind,
        "average_rpe": _avg(l.rpe for l in done),
        "rpe_vs_target": _avg(rpe_gap),
        "longest_run_minutes": max((l.minutes or 0 for l in runs), default=None),
        "run_km": round(sum((l.distance_m or 0) for l in runs) / 1000, 1) if runs else None,
        "pain_flags": sum(l.pain_flag for l in recent),
        "last_7_days": [{"day": l.day.isoformat(), "type": l.session_type or l.kind, "status": l.status,
                         "minutes": l.minutes, "rpe": l.rpe, "target_rpe": l.target_rpe,
                         "pain": l.pain_flag or None}
                        for l in recent if l.day > today - timedelta(days=7)],
    }


def health_summary(today: date, days: list[HealthDay]) -> dict | None:
    if not days:
        return None
    last7 = [d for d in days if d.day > today - timedelta(days=7)]
    prev = [d for d in days if today - timedelta(days=28) < d.day <= today - timedelta(days=7)]
    latest_vo2 = next((d.vo2max for d in sorted(days, key=lambda d: d.day, reverse=True) if d.vo2max), None)
    return {
        "resting_hr_7d": _avg(d.resting_hr for d in last7),
        "resting_hr_before": _avg(d.resting_hr for d in prev),
        "hrv_ms_7d": _avg(d.hrv_ms for d in last7),
        "hrv_ms_before": _avg(d.hrv_ms for d in prev),
        "sleep_hours_7d": (round(a / 60, 1) if (a := _avg(d.sleep_minutes for d in last7)) else None),
        "vo2max_latest": latest_vo2,
        "active_energy_kcal_7d": _avg(d.active_energy_kcal for d in last7),
    }


def state_summary(state: AthleteState | dict | None) -> dict | None:
    if state is None:
        return None
    d = state.to_dict() if isinstance(state, AthleteState) else dict(state)
    keep = ("day", "acute_load", "chronic_load", "load_ratio", "readiness", "hrv_vs_baseline_pct",
            "rhr_vs_baseline_bpm", "low_recovery_days_14d", "adherence_2w", "adherence_4w",
            "rpe_delta_wk1", "rpe_delta_wk2", "endurance_trend", "endurance_change_pct", "pain_flags_14d")
    def plain(v):
        if hasattr(v, "isoformat"):
            return v.isoformat()
        return float(v) if isinstance(v, Decimal) else v
    return {k: plain(v) for k, v in d.items() if k in keep}


def build_context(today: date, logs: list[LogRow], health: list[HealthDay],
                  state: AthleteState | dict | None) -> dict:
    out: dict = {}
    if (t := training_summary(today, logs)) is not None:
        out["recent_training"] = t
    if (h := health_summary(today, health)) is not None:
        out["health"] = h
    if (s := state_summary(state)) is not None:
        out["athlete_state"] = s
    return out


# --- Database (psycopg cursor) -------------------------------------------------

def ai_allowed(cur, user_id) -> bool:
    """Whether the athlete agreed to their data going to Google Gemini.
    Checked before every use: without a yes the rules do the work and
    nothing is sent (Prakhar 2026-12-24)."""
    cur.execute("select health.has_consent(%s, 'ai_processing')", (user_id,))
    return bool(cur.fetchone()[0])


def load_context(cur, user_id, today: date) -> dict:
    """Recent training for everyone; health only with the health_sync
    consent (the same consent that lets the phone upload it)."""
    from .feedback_db import _logs  # same query the feedback loop uses
    logs = _logs(cur, user_id, today - timedelta(days=28), today)
    health: list[HealthDay] = []
    cur.execute("select health.has_consent(%s, 'health_sync')", (user_id,))
    row = cur.fetchone()
    if row and row[0]:
        cur.execute("""select day, resting_hr, hrv_ms, sleep_minutes, vo2max, active_energy_kcal
                         from metrics.daily_metrics where user_id = %s and day > %s and day <= %s
                        order by day""", (user_id, today - timedelta(days=28), today))
        health = [HealthDay(d, float(r) if r is not None else None, float(h) if h is not None else None, s,
                            float(v) if v is not None else None, e) for d, r, h, s, v, e in cur.fetchall()]
    cur.execute("""select day, acute_load, chronic_load, load_ratio, readiness, hrv_vs_baseline_pct,
                          rhr_vs_baseline_bpm, low_recovery_days_14d, adherence_2w, adherence_4w,
                          rpe_delta_wk1, rpe_delta_wk2, endurance_trend, endurance_change_pct, pain_flags_14d
                     from metrics.athlete_state where user_id = %s order by day desc limit 1""", (user_id,))
    srow = cur.fetchone()
    state = None
    if srow:
        keys = ("day", "acute_load", "chronic_load", "load_ratio", "readiness", "hrv_vs_baseline_pct",
                "rhr_vs_baseline_bpm", "low_recovery_days_14d", "adherence_2w", "adherence_4w",
                "rpe_delta_wk1", "rpe_delta_wk2", "endurance_trend", "endurance_change_pct", "pain_flags_14d")
        state = dict(zip(keys, srow))
    if health:
        cur.execute("""insert into ops.audit_log (actor_type, actor_id, subject_user_id, action, resource, reason)
                       values ('ai', 'gemini', %s, 'read', 'metrics.daily_metrics', 'plan coaching context')""",
                    (user_id,))
    return build_context(today, logs, health, state)
