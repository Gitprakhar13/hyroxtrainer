#!/usr/bin/env python3
"""User-story smoke tests against a deployed Core API and Supabase project.

Signs in as fresh anonymous (guest) users, so it never touches a real
account. Run it against the dev project only:

    python3 scripts/api_story_tests.py

It reads SUPABASE_URL, SUPABASE_ANON_KEY and CORE_API_URL from
ios/Config/Secrets.xcconfig unless they are set in the environment.
Each check prints PASS or FAIL with its story id; the exit code is the
number of failures.
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def secrets() -> dict[str, str]:
    out: dict[str, str] = {}
    path = ROOT / "ios/Config/Secrets.xcconfig"
    if path.exists():
        for line in path.read_text().splitlines():
            m = re.match(r"\s*([A-Z_]+)\s*=\s*(.*?)\s*$", line)
            if m and not line.strip().startswith("//"):
                out[m.group(1)] = m.group(2).replace("$()", "")
    for k in ("SUPABASE_URL", "SUPABASE_ANON_KEY", "CORE_API_URL"):
        if os.environ.get(k):
            out[k] = os.environ[k]
    return out


S = secrets()
SUPA = S["SUPABASE_URL"].rstrip("/")
ANON = S["SUPABASE_ANON_KEY"]
API = S["CORE_API_URL"].rstrip("/")
results: list[tuple[str, str, bool, str]] = []


def check(story: str, name: str, ok: bool, detail: str = "") -> bool:
    results.append((story, name, ok, detail))
    print(f"{'PASS' if ok else 'FAIL'}  [{story}] {name}{'  -- ' + detail if detail and not ok else ''}")
    return ok


def call(method: str, url: str, body=None, token: str | None = None, headers: dict | None = None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("content-type", "application/json")
    if token:
        req.add_header("authorization", f"Bearer {token}")
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw.decode(errors="replace")


def guest() -> dict:
    status, body = call("POST", f"{SUPA}/auth/v1/signup", {}, headers={"apikey": ANON})
    assert status == 200 and body.get("access_token"), (status, body)
    return body


def api(method, path, token, body=None, headers=None):
    return call(method, f"{API}/v1{path}", body, token, headers)


def build(token, request, key=None):
    status, created = api("POST", "/plans", token, request, {"idempotency-key": key or str(uuid.uuid4())})
    if status != 202:
        return status, created, None
    deadline = time.time() + 90
    while time.time() < deadline:
        _, job = api("GET", f"/jobs/{created['job_id']}", token)
        if job.get("status") in ("succeeded", "failed", "dead"):
            return status, created, job
        time.sleep(1)
    return status, created, {"status": "timeout"}


def all_weeks(tree):
    return [w for p in tree.get("phases", []) for w in p.get("weeks", [])]


def today_iso(shift=0):
    return (dt.date.today() + dt.timedelta(days=shift)).isoformat()


def main() -> int:
    # --- ACC: guest account, tokens, staying signed in ------------------
    g = guest()
    tok = g["access_token"]
    check("ACC-3", "Guest account is created silently", g["user"].get("is_anonymous") is True)
    s, me = api("GET", "/me", tok)
    check("ACC-3", "Core API knows the new guest (/v1/me)", s == 200, f"{s} {me}")
    s, _ = api("GET", "/me", None)
    check("SEC", "No token is refused (401)", s == 401)
    s, _ = api("GET", "/me", tok[:-4] + "abcd")
    check("SEC", "Tampered token is refused (401)", s == 401)

    s, ref = call("POST", f"{SUPA}/auth/v1/token?grant_type=refresh_token",
                  {"refresh_token": g["refresh_token"]}, headers={"apikey": ANON})
    ok = s == 200 and ref.get("access_token")
    check("STAY", "Refresh token gives a new access token (stays signed in after the hour)", bool(ok), f"{s}")
    if ok:
        s2, _ = api("GET", "/me", ref["access_token"])
        check("STAY", "Refreshed token works with the Core API", s2 == 200, f"{s2}")
        tok = ref["access_token"]
        g["refresh_token"] = ref["refresh_token"]

    # --- No plan yet -------------------------------------------------------
    s, t = api("GET", f"/today?date={today_iso()}", tok)
    check("TODAY", "Today with no plan returns 200 and no plan", s == 200 and not t.get("plan"), f"{s} {t}")

    # --- PLN-1: build a plan (finish, no race) ---------------------------
    req = {"name": "Training block", "tier": "finisher", "start_date": today_iso(), "days_per_week": 4,
           "max_session_minutes": 75,
           "goal": {"type": "finish", "format": "singles", "division": "open", "weight_class": "men"},
           "benchmarks": {"five_km_s": 27 * 60 + 30}}
    key = str(uuid.uuid4())
    s, created, job = build(tok, req, key)
    check("PLN-1", "Create plan returns 202 and a job", s == 202, f"{s} {created}")
    check("PLN-1", "Plan job succeeds within 90 s", job and job.get("status") == "succeeded", f"{job}")
    s2, again = api("POST", "/plans", tok, req, {"idempotency-key": key})
    check("PLN-1", "Same Idempotency-Key returns the same job (no double plan on retry)",
          s2 == 202 and again.get("job_id") == created.get("job_id"), f"{s2} {again}")
    plan_a = job["result"]["plan_id"] if job and job.get("result") else None
    s, tree = api("GET", f"/plans/{plan_a}", tok)
    check("PLN-1", "Draft plan loads", s == 200 and tree.get("status") == "draft", f"{s}")
    weeks = all_weeks(tree)
    check("PLN-1", "No-race plan is 12 weeks", len(weeks) == 12, f"{len(weeks)} weeks")
    start = dt.date.fromisoformat(tree["start_date"])
    check("PLN-1", "Plan starts on a Monday", start.weekday() == 0, f"start {start}")
    per_week = [len([x for x in w["sessions"] if x["status"] != "removed"]) for w in weeks]
    check("PLN-1", "Sessions per week match 4 days a week (deload weeks may be lighter)",
          all(n <= 4 for n in per_week) and max(per_week) == 4, f"{per_week}")
    too_long = [x["title"] for w in weeks for x in w["sessions"] if (x.get("target_minutes") or 0) > 75]
    check("PLN-1", "No session is longer than the 75 min asked for", not too_long, f"{too_long[:5]}")
    blocks_ok = all(x.get("blocks") for w in weeks for x in w["sessions"] if x["kind"] != "rest")
    check("PLN-2", "Every session has moves (blocks) for the session sheet", blocks_ok)
    days = [x["scheduled_on"] for w in weeks for x in w["sessions"] if x["status"] == "planned"]
    check("PLN-1", "No two sessions on the same day", len(days) == len(set(days)))

    s, acc = api("POST", f"/plans/{plan_a}/accept", tok)
    check("PLN-1", "Accept makes the draft active", s == 200 and acc.get("status") == "active", f"{s}")

    # Today on a day inside the plan (the first Monday).
    s, t = api("GET", f"/today?date={start.isoformat()}", tok)
    check("TODAY", "Today on the plan's first day shows the plan and its week",
          s == 200 and t.get("plan", {}).get("id") == plan_a and t.get("week"), f"{s}")
    s, t0 = api("GET", f"/today?date={today_iso()}", tok)
    if start > dt.date.today():
        check("TODAY", "Before the plan starts, Today returns the next session",
              s == 200 and t0.get("next_session"), f"{s} {list(t0.keys()) if isinstance(t0, dict) else t0}")

    # --- PLN-2: move, skip, undo -----------------------------------------
    w1 = weeks[0]
    planned = [x for x in w1["sessions"] if x["status"] == "planned"]
    first = planned[0]
    taken = {x["scheduled_on"] for x in planned}
    week_days = [(dt.date.fromisoformat(w1["start_date"]) + dt.timedelta(days=i)).isoformat() for i in range(7)]
    free = [d for d in week_days if d not in taken and d >= today_iso()]
    if free:
        s, moved = api("PATCH", f"/sessions/{first['id']}", tok, {"scheduled_on": free[0]})
        check("PLN-2", "Move a session to a free day in its week", s == 200 and moved.get("scheduled_on") == free[0], f"{s} {moved}")
        s, back = api("PATCH", f"/sessions/{first['id']}", tok, {"scheduled_on": first["scheduled_on"]})
        check("PLN-2", "Undo the move", s == 200, f"{s} {back}")
    other = planned[1]["scheduled_on"]
    s, body = api("PATCH", f"/sessions/{first['id']}", tok, {"scheduled_on": other})
    check("PLN-2", "Moving onto a day that already has a session is refused (409)", s == 409, f"{s} {body}")
    nxt = (dt.date.fromisoformat(w1["start_date"]) + dt.timedelta(days=8)).isoformat()
    s, body = api("PATCH", f"/sessions/{first['id']}", tok, {"scheduled_on": nxt})
    check("PLN-2", "Moving outside the session's week is refused (422)", s == 422, f"{s} {body}")
    s, sk = api("PATCH", f"/sessions/{first['id']}", tok, {"status": "skipped"})
    check("PLN-2", "Skip a session", s == 200 and sk.get("status") == "skipped", f"{s}")
    s, un = api("PATCH", f"/sessions/{first['id']}", tok, {"status": "planned"})
    check("PLN-2", "Undo the skip (put it back)", s == 200 and un.get("status") == "planned", f"{s}")

    # --- LOG: logging, idempotency ---------------------------------------
    log = {"session_id": first["id"], "completed_at": dt.datetime.now(dt.timezone.utc).isoformat(),
           "status": "completed", "duration_minutes": 50, "rpe": 7, "pain_flag": False}
    lk = str(uuid.uuid4())
    s1, l1 = api("POST", "/logs", tok, log, {"idempotency-key": lk})
    s2, l2 = api("POST", "/logs", tok, log, {"idempotency-key": lk})
    check("LOG", "Log a session (201)", s1 == 201, f"{s1} {l1}")
    check("LOG", "Resending the same log (offline retry) does not log twice",
          s2 == 200 and isinstance(l2, dict) and l2.get("id") == l1.get("id"), f"{s2}")
    s, logs = api("GET", f"/logs?from={today_iso(-182)}&to={today_iso(1)}", tok)
    check("PROG", "History lists the log", s == 200 and any(x["id"] == l1.get("id") for x in logs.get("logs", [])), f"{s}")

    # --- PLN-1b: injuries need consent; race plan with goal time -----------
    race_day = (dt.date.today() + dt.timedelta(weeks=10)).isoformat()
    req_b = {"name": "Race plan", "tier": "racer", "start_date": today_iso(), "days_per_week": 5,
             "max_session_minutes": 90,
             "goal": {"type": "target", "target_seconds": 85 * 60, "race_date": race_day,
                      "format": "singles", "division": "open", "weight_class": "women"},
             "benchmarks": {"five_km_s": 22 * 60 + 30},
             "constraints": {"avoid_body_areas": ["knees"], "intensity_cap": 7}}
    s, body = api("POST", "/plans", tok, req_b, {"idempotency-key": str(uuid.uuid4())})
    check("INT-4", "Injuries without health consent are refused (403 consent_required)",
          s == 403 and "consent" in json.dumps(body), f"{s} {body}")
    s, body = api("POST", "/me/consents", tok, {"scope": "health_data", "policy_version": "v1"})
    check("INT-4", "Grant health data consent", s in (200, 201), f"{s} {body}")
    s, created, job = build(tok, req_b)
    check("INT-4", "Race plan with injuries builds after consent", job and job.get("status") == "succeeded", f"{s} {job}")
    plan_b = job["result"]["plan_id"] if job and job.get("result") else None
    s, tree_b = api("GET", f"/plans/{plan_b}", tok)
    if s == 200:
        last = max(x["scheduled_on"] for w in all_weeks(tree_b) for x in w["sessions"])
        check("PLN-1", "No session on or after race day", last < race_day, f"last {last} race {race_day}")
        check("PLN-1", "Racer plan has a predicted finish", bool(tree_b.get("prediction")), "")
        rpes = [x.get("target_rpe") or 0 for w in all_weeks(tree_b) for x in w["sessions"]]
        check("INT-4", "'Keep effort moderate' caps every session at RPE 7", max(rpes) <= 7, f"max RPE {max(rpes)}")
        knee = [b["exercise_id"] for w in all_weeks(tree_b) for x in w["sessions"] for b in x["blocks"]
                if b.get("exercise_id") in ("jump_squat", "box_jump", "pistol_squat")]
        check("INT-4", "Knee injury keeps jumping/pistol moves out", not knee, f"{knee[:5]}")

    # --- PLN-3: switching plans ------------------------------------------
    s, acc_b = api("POST", f"/plans/{plan_b}/accept", tok)
    check("PLN-3", "Accept a second plan", s == 200 and acc_b.get("status") == "active", f"{s}")
    s, lst = api("GET", "/plans", tok)
    st = {p["id"]: p["status"] for p in lst.get("plans", [])}
    check("PLN-3", "The first plan is paused, the new one active", st.get(plan_a) == "paused" and st.get(plan_b) == "active", f"{st}")
    check("PLN-3", "Only one active plan", list(st.values()).count("active") == 1, f"{st}")
    s, act = api("POST", f"/plans/{plan_a}/activate", tok)
    s2, lst = api("GET", "/plans", tok)
    st = {p["id"]: p["status"] for p in lst.get("plans", [])}
    check("PLN-3", "Switch back to the first plan", s == 200 and st.get(plan_a) == "active" and st.get(plan_b) == "paused", f"{s} {st}")
    s, t = api("GET", f"/today?date={today_iso()}", tok)
    check("PLN-3", "Today follows the switched-to plan", t.get("plan", {}).get("id") == plan_a, f"{t.get('plan')}")
    s, t = api("POST", f"/plans/{plan_a}/accept", tok)
    check("PLN-3", "Accepting an already active plan is refused (409)", s == 409, f"{s}")

    # --- Validation the app relies on ------------------------------------
    bad = dict(req, goal={"type": "target", "format": "singles"})
    s, _ = api("POST", "/plans", tok, bad, {"idempotency-key": str(uuid.uuid4())})
    check("INT-2", "'Hit a time' without a time is refused", s in (400, 422), f"{s}")
    bad = dict(req, goal=dict(req["goal"], race_date=today_iso(-3)))
    s, _ = api("POST", "/plans", tok, bad, {"idempotency-key": str(uuid.uuid4())})
    check("INT-1", "A race date in the past is refused", s in (400, 422), f"{s}")
    near = dict(req, goal=dict(req["goal"], race_date=today_iso(9)))
    s, _, job = build(tok, near)
    check("INT-1", "A race 9 days out either builds or fails cleanly (no stuck job)",
          job is not None and job.get("status") in ("succeeded", "failed", "dead"), f"{s} {job}")
    doubles = dict(req, goal=dict(req["goal"], format="doubles"))
    s, _, job = build(tok, doubles)
    check("INT-1", "Doubles format builds a plan", job is not None and job.get("status") == "succeeded", f"{s} {job}")
    relay = dict(req, goal=dict(req["goal"], format="relay"))
    s, _, job = build(tok, relay)
    check("INT-1", "Relay format builds a plan", job is not None and job.get("status") == "succeeded", f"{s} {job}")
    for d in (3, 6):
        r = dict(req, days_per_week=d, max_session_minutes=45)
        s, _, job = build(tok, r)
        check("INT-3", f"{d} days a week, 45 min sessions builds", job is not None and job.get("status") == "succeeded", f"{s} {job}")

    # --- Privacy: another person can't see this plan ---------------------
    other_tok = guest()["access_token"]
    s, _ = api("GET", f"/plans/{plan_a}", other_tok)
    check("SEC", "Another user can't read my plan (404)", s == 404, f"{s}")
    s, _ = api("PATCH", f"/sessions/{first['id']}", other_tok, {"status": "skipped"})
    check("SEC", "Another user can't skip my session (404)", s == 404, f"{s}")

    # --- Sign out ends the session (before any delete) -------------------
    s, _ = call("POST", f"{SUPA}/auth/v1/logout?scope=local", {}, tok, {"apikey": ANON})
    check("ACC-5", "Sign out succeeds", s in (200, 204), f"{s}")
    s, _ = call("POST", f"{SUPA}/auth/v1/token?grant_type=refresh_token",
                {"refresh_token": g["refresh_token"]}, headers={"apikey": ANON})
    check("ACC-5", "After sign out the old refresh token no longer works", s >= 400, f"{s}")

    # --- PROF: edit profile and delete the account (a separate guest) ----
    d = guest()
    dtok = d["access_token"]
    tag = f"story_{uuid.uuid4().hex[:8]}"
    s, prof = api("PATCH", "/me", dtok, {"username": tag, "display_name": "Story Tester", "name_source": "custom"})
    check("PROF-1", "Edit username and display name", s == 200 and prof.get("username") == tag, f"{s} {prof}")
    s, body = api("PATCH", "/me", dtok, {"email": "someone@example.com"})
    check("PROF-1", "Email can't be changed (422 email_immutable)", s == 422, f"{s} {body}")
    s, _ = api("PUT", "/me/photo", dtok, {"content_type": "image/png", "data": "iVBORw0KGgo="})
    check("PROF-2", "Set an account photo", s == 200, f"{s}")
    s, _ = api("DELETE", "/me", dtok)
    check("PROF-3", "Delete my account (DELETE /v1/me)", s == 204, f"{s}")
    s, _ = api("GET", "/me", dtok)
    check("PROF-3", "After delete, the account's token no longer works (401)", s == 401, f"{s}")
    s, _ = call("POST", f"{SUPA}/auth/v1/token?grant_type=refresh_token",
                {"refresh_token": d["refresh_token"]}, headers={"apikey": ANON})
    check("PROF-3", "After delete, the refresh token no longer works", s >= 400, f"{s}")

    fails = [r for r in results if not r[2]]
    print(f"\n{len(results) - len(fails)} passed, {len(fails)} failed")
    if "--json" in sys.argv:
        Path(sys.argv[sys.argv.index("--json") + 1]).write_text(json.dumps(
            [{"story": a, "check": b, "pass": c, "detail": d} for a, b, c, d in results], indent=1))
    return len(fails)


if __name__ == "__main__":
    sys.exit(main())
