"""The weekly AI coach review (Prakhar 2026-11-28: once a week the coach
re-evaluates each plan and proposes the changes needed; the athlete accepts
or declines each one).

Runs on the weekly feedback.evaluate job that schedule_weekly already
queues every Sunday evening. Gemini reads the athlete (intake, recent
training, health summaries, athlete state), the next two weeks of the plan
and what the safety rules found, and proposes at most two changes in the
suggestion types the app already shows: swap sessions for recovery, scale
sessions, or rebuild the weeks ahead.

Hard limits stay in code: safety rule suggestions (pain, red readiness) are
always kept as the rules wrote them; the coach can only touch sessions it
was shown; scale factors and rebuilds stay within the tier's limits; the
taper is never rebuilt. If Gemini fails, the rule suggestions are used.
"""

from __future__ import annotations

import json
import time
from dataclasses import dataclass
from datetime import date, timedelta

from .feedback import AthleteState, Draft, PlanContext, next_monday

COACH_PROMPT_VERSION = "coach-2026-11-28b"
MAX_SUGGESTIONS = 2
REVIEW_BUDGET_S = 60  # past it the rule suggestions are used
SCALE_MIN = 0.5
REBUILD_MIN = 0.7
RPE_CAP_MIN, RPE_CAP_MAX = 3, 8
GROUPS = ["safety", "goal", "adherence", "progress"]

SYSTEM = """You are the athlete's Hyrox coach doing the weekly review in a training app.
Look at how the last weeks went (sessions done, effort versus plan, pain, sleep, HRV,
resting heart rate, VO2 max) and decide what, if anything, to change in the plan.
Changes are proposals: the athlete accepts or declines each one in the app.

- Propose at most two changes, and none if the plan fits. Fewer, better changes win.
- Prefer the smallest change that solves the problem: adjust a few sessions before
  rebuilding the weeks ahead.
- Safety first: pain, poor recovery or a load spike mean easing off, never adding.
- Poor recovery (HRV down, resting heart rate up, short sleep, readiness amber or red on
  several days) calls for lower intensity first: scale_sessions with an rpe_cap keeps the
  session but makes it easier. Swap to recovery when it is red or keeps dipping.
- Progress: if sessions feel easy and everything is done, a little more is fine.
- Adherence: if sessions are being missed, make the plan fit the athlete's life.
- Write the title in 2 to 6 words and the reason in 1 to 3 plain, warm sentences that
  name what you saw ("your heart rate variability was 12% below normal on 4 days") and
  what changes.
- The athlete reads the title, reason and summary: no short forms or jargon. Never write
  RPE, HR, HRV, bpm or VO2 max; say "effort 6 out of 10", "heart rate", "heart rate
  variability", "beats a minute" and "cardio fitness".
"""


def review_schema(session_ids: list[str], rule_ids: list[str]) -> dict:
    change = {
        "type": "OBJECT",
        "properties": {
            "kind": {"type": "STRING", "enum": ["keep_rule", "swap_to_recovery", "scale_sessions", "rebuild_ahead"]},
            "rule_id": {"type": "STRING", "enum": rule_ids or ["none"], "nullable": True,
                        "description": "keep_rule only: the rule suggestion to keep (you may reword it)"},
            "group": {"type": "STRING", "enum": GROUPS},
            "title": {"type": "STRING"},
            "reason": {"type": "STRING"},
            "session_ids": {"type": "ARRAY", "items": {"type": "STRING", "enum": session_ids or ["none"]},
                            "description": "swap_to_recovery and scale_sessions: which upcoming sessions"},
            "factor": {"type": "NUMBER", "nullable": True,
                       "description": "scale_sessions: new length as a share of planned, e.g. 0.8 or 1.05"},
            "rpe_cap": {"type": "INTEGER", "nullable": True,
                        "description": "scale_sessions: lower the intensity so no step is harder than this RPE (3 to 8)"},
            "volume_factor": {"type": "NUMBER", "nullable": True,
                              "description": "rebuild_ahead: volume of the weeks ahead vs planned, e.g. 0.85"},
            "days_per_week": {"type": "INTEGER", "nullable": True,
                              "description": "rebuild_ahead: a new number of training days, 3 to 6"},
        },
        "required": ["kind", "group", "title", "reason"],
        "propertyOrdering": ["kind", "rule_id", "group", "title", "reason", "session_ids", "factor",
                             "rpe_cap", "volume_factor", "days_per_week"],
    }
    return {"type": "OBJECT", "properties": {
        "summary": {"type": "STRING", "description": "One or two sentences on how the week went"},
        "changes": {"type": "ARRAY", "items": change}}, "required": ["summary", "changes"]}


@dataclass
class Review:
    drafts: list[Draft]
    summary: str | None
    source: str  # ai | rules


def _upcoming_rows(plan: PlanContext, today: date) -> list:
    end = today + timedelta(days=14)
    return [r for r in plan.upcoming if today <= r.day <= end and r.type != "rest" and not r.done]


def build_prompt(brief: dict, state: AthleteState, plan: PlanContext, rule_drafts: list[Draft],
                 today: date) -> str:
    rows = _upcoming_rows(plan, today)
    upcoming = [{"id": r.id, "date": r.day.isoformat(), "type": r.type, "minutes": r.target_minutes,
                 "rpe": r.target_rpe, "key": r.is_key, "taper": r.in_taper} for r in rows]
    rules = [{"rule_id": d.rule_id, "group": d.group, "title": d.title, "reason": d.reason,
              "change": d.change.get("op")} for d in rule_drafts]
    limits = {
        "max_increase": f"{plan.max_weekly_increase:.0%}",
        "taper_starts": plan.taper_start.isoformat() if plan.taper_start else None,
        "can_rebuild": plan.can_regenerate and (plan.taper_start is None or next_monday(today) < plan.taper_start),
        "days_per_week": plan.days_per_week,
    }
    return (
        f"Weekly review for {today.isoformat()}.\n\n"
        f"Athlete:\n{json.dumps(brief, indent=1, default=str)}\n\n"
        f"Athlete state today:\n{json.dumps(state.to_dict(), indent=1)}\n\n"
        f"Next 14 days of the plan:\n{json.dumps(upcoming, indent=1)}\n\n"
        f"What the safety and progress rules found (keep_rule keeps one, reworded if you like):\n"
        f"{json.dumps(rules, indent=1)}\n\n"
        f"Limits: scale between {SCALE_MIN} and {1 + plan.max_weekly_increase:.2f}; rpe_cap between "
        f"{RPE_CAP_MIN} and {RPE_CAP_MAX} (only with a factor of 1.0 or less); rebuild volume between "
        f"{REBUILD_MIN} and {1 + plan.max_weekly_increase:.2f}; never change taper sessions; "
        f"rebuild only if can_rebuild.\n{json.dumps(limits)}\n"
    )


def _clean_text(s, n: int) -> str:
    return " ".join(str(s or "").split())[:n]


def to_drafts(data: dict, plan: PlanContext, rule_drafts: list[Draft], today: date) -> list[Draft]:
    """Gemini's changes as suggestions, or ValueError if any breaks a limit."""
    rows = {r.id: r for r in _upcoming_rows(plan, today)}
    by_rule = {d.rule_id: d for d in rule_drafts}
    monday = next_monday(today)
    cap = 1 + plan.max_weekly_increase
    can_rebuild = plan.can_regenerate and (plan.taper_start is None or monday < plan.taper_start)
    out: list[Draft] = []
    for i, c in enumerate((data.get("changes") or [])[:MAX_SUGGESTIONS], start=1):
        kind = c.get("kind")
        title, reason = _clean_text(c.get("title"), 60), _clean_text(c.get("reason"), 400)
        group = c.get("group") if c.get("group") in GROUPS else "progress"
        if not title or not reason:
            raise ValueError("change without a title or reason")
        if kind == "keep_rule":
            base = by_rule.get(c.get("rule_id"))
            if base is None:
                raise ValueError(f"unknown rule {c.get('rule_id')}")
            out.append(Draft(base.rule_id, base.group, base.scope, title, reason, base.change, base.affects_from,
                             base.affects_to, base.affects_sessions, base.expires_in_days,
                             {**base.evidence, "worded_by": "ai"}))
            continue
        ids = list(dict.fromkeys(c.get("session_ids") or []))
        if kind in ("swap_to_recovery", "scale_sessions"):
            picked = [rows[x] for x in ids if x in rows]
            if not picked or len(picked) != len(ids):
                raise ValueError("change names sessions it was not shown")
            if any(r.in_taper for r in picked):
                raise ValueError("change touches the taper")
            picked.sort(key=lambda r: r.day)
            if kind == "swap_to_recovery":
                change = {"op": "swap", "to": "recovery", "session_ids": [r.id for r in picked]}
            else:
                factor = float(c.get("factor") or 1.0)
                rpe_cap = c.get("rpe_cap")
                if not SCALE_MIN <= factor <= cap + 1e-9 or (factor == 1.0 and rpe_cap is None):
                    raise ValueError(f"scale factor {factor} out of range")
                change = {"op": "scale", "factor": round(factor, 2), "session_ids": [r.id for r in picked]}
                if rpe_cap is not None:
                    rpe_cap = int(rpe_cap)
                    if not RPE_CAP_MIN <= rpe_cap <= RPE_CAP_MAX:
                        raise ValueError(f"rpe cap {rpe_cap} out of range")
                    if factor > 1.0:
                        raise ValueError("an rpe cap eases a session; it can't also lengthen it")
                    change["rpe_cap"] = rpe_cap
            scope = "today" if picked[-1].day <= today + timedelta(days=1) else "week"
            out.append(Draft(f"AI-{i}", group, scope, title, reason, change, picked[0].day, picked[-1].day,
                             len(picked), 7, {"by": "ai"}))
        elif kind == "rebuild_ahead":
            if not can_rebuild:
                raise ValueError("rebuild not allowed now")
            change = {"op": "regenerate", "from_date": monday.isoformat(), "by": "ai", "reason": reason}
            vf, days = c.get("volume_factor"), c.get("days_per_week")
            if vf is not None:
                vf = float(vf)
                if not REBUILD_MIN <= vf <= cap + 1e-9:
                    raise ValueError(f"volume factor {vf} out of range")
                change["volume_factor"] = round(vf, 2)
            if days is not None:
                if not 3 <= int(days) <= 6:
                    raise ValueError("days per week out of range")
                change["days_per_week"] = int(days)
            out.append(Draft(f"AI-{i}", group, "program", title, reason, change, monday, plan.taper_start, 0, 7,
                             {"by": "ai"}))
        else:
            raise ValueError(f"unknown change kind {kind}")
    return out


def weekly_review(client, brief: dict, state: AthleteState, plan: PlanContext, rule_drafts: list[Draft],
                  today: date) -> Review:
    """Gemini's suggestions, with the rules' safety suggestions always kept.
    Falls back to the rule suggestions on any error."""
    safety = [d for d in rule_drafts if d.rule_id in ("S1", "W1", "W3")]
    try:
        rows = _upcoming_rows(plan, today)
        data = client.generate_json(SYSTEM, build_prompt(brief, state, plan, rule_drafts, today),
                                    review_schema([r.id for r in rows], [d.rule_id for d in rule_drafts]),
                                    max_output_tokens=4096, thinking_budget=1024, lite=True,
                                    step="weekly_review", deadline=time.monotonic() + REVIEW_BUDGET_S)
        drafts = to_drafts(data, plan, rule_drafts, today)
    except Exception as exc:  # outage, bad JSON, a change outside the limits
        from .log import log
        log("ERROR", f"Weekly AI review fell back to the rules: {type(exc).__name__}: {exc}"[:500])
        return Review(rule_drafts, f"rules ({type(exc).__name__})", "rules")
    kept = {d.rule_id for d in drafts}
    return Review([d for d in safety if d.rule_id not in kept] + drafts,
                  _clean_text(data.get("summary"), 300) or None, "ai")
