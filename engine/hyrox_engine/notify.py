"""Coach notifications (Prakhar 2026-11-28): a push when the coach suggests
a plan change or finishes the weekly review, and "great work" notes after
workouts and streaks, to keep the athlete going.

Messages are queued in notify.messages and sent by the drain (every sweep,
so at most about 5 minutes late). Limits, all [Guess] values a coach can
tune:
- Quiet hours 9 PM to 8 AM in the phone's time zone: a message due then
  waits until 8 AM.
- At most one motivational message (great_work or streak) per local day.
- A suggestion push waits 30 minutes (the athlete is usually still in the
  app when it appears) and is dropped if it was decided or has expired.
- "Your plan is ready" goes out at once, quiet hours or not: the person
  asked for the plan a minute ago. It is dropped if the plan was already
  started or thrown away.
- Each suggestion, weekly review and day is sent at most once.

Sending uses APNs with a token key (.p8) from Secret Manager. Without the
key the messages are marked skipped, so nothing piles up.
"""

from __future__ import annotations

import json
import os
import threading
import time
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from .feedback import LogRow, PlannedRow
from .log import log

QUIET_START_HOUR = 21
QUIET_END_HOUR = 8
SUGGESTION_DELAY = timedelta(minutes=30)
GREAT_WORK_DELAY = timedelta(minutes=45)
MOTIVATION_KINDS = ("great_work", "streak")
STREAK_MILESTONES = (3, 5, 10, 15, 20, 30, 40, 50)
DEFAULT_TZ = "America/New_York"


# --- Pure parts: timing and wording ------------------------------------------

def zone(name: str | None) -> ZoneInfo:
    try:
        return ZoneInfo(name or DEFAULT_TZ)
    except (ZoneInfoNotFoundError, ValueError):
        return ZoneInfo(DEFAULT_TZ)


def outside_quiet_hours(when: datetime, tz: str | None) -> datetime:
    """`when`, or 8 AM local if that falls in quiet hours (UTC out)."""
    z = zone(tz)
    local = when.astimezone(z)
    if QUIET_END_HOUR <= local.hour < QUIET_START_HOUR:
        return when
    day = local.date() if local.hour < QUIET_END_HOUR else local.date() + timedelta(days=1)
    return datetime(day.year, day.month, day.day, QUIET_END_HOUR, tzinfo=z).astimezone(timezone.utc)


def local_day(when: datetime, tz: str | None) -> date:
    return when.astimezone(zone(tz)).date()


def streak(planned: list[PlannedRow], today: date) -> int:
    """Planned training sessions done in a row, newest first, up to today.
    Today's session only counts once it is done (it can still happen)."""
    rows = sorted((p for p in planned if p.type != "rest" and p.day <= today), key=lambda p: p.day, reverse=True)
    n = 0
    for p in rows:
        if p.done:
            n += 1
        elif p.day == today:
            continue
        else:
            break
    return n


def week_progress(planned: list[PlannedRow], today: date) -> tuple[int, int]:
    """(done, planned) training sessions in today's Monday-to-Sunday week."""
    monday = today - timedelta(days=today.weekday())
    week = [p for p in planned if p.type != "rest" and monday <= p.day <= monday + timedelta(days=6)]
    return sum(p.done for p in week), len(week)


KIND_WORDS = {"run": "run", "strength": "strength session", "stations": "station work",
              "recovery": "recovery session", "other": "workout"}


@dataclass(frozen=True)
class Message:
    kind: str
    ref: str
    title: str
    body: str
    data: dict
    send_after: datetime


def great_work(log_row: LogRow, planned: list[PlannedRow], today: date, now: datetime) -> Message:
    """The note after a completed workout: a streak milestone when there is
    one, otherwise how the week is going."""
    n = streak(planned, today)
    done, total = week_progress(planned, today)
    what = KIND_WORDS.get(log_row.kind or "", "workout")
    done_what = f"{log_row.minutes}-minute {what}" if log_row.minutes else f"Today's {what}"
    if n in STREAK_MILESTONES:
        return Message("streak", f"streak:{today.isoformat()}", f"{n} sessions in a row",
                       f"That's {n} planned sessions done back to back. Consistency like this is what "
                       "builds race fitness. Keep it rolling.",
                       {"streak": n}, now + GREAT_WORK_DELAY)
    if total and done >= total:
        body = f"{done_what} done, and that's every session this week. Enjoy the rest, you earned it."
        title = "Week complete"
    elif total:
        left = total - done
        body = f"{done_what} in the bank. {done} of {total} sessions done this week, {left} to go."
        title = "Great work today"
    else:
        body = f"{done_what} in the bank. Every session adds up on race day."
        title = "Great work today"
    return Message("great_work", f"day:{today.isoformat()}", title, body[:240],
                   {"week_done": done, "week_planned": total, "streak": n}, now + GREAT_WORK_DELAY)


def suggestion_message(suggestion_id: str, title: str, reason: str, now: datetime) -> Message:
    return Message("suggestion", f"suggestion:{suggestion_id}", "Your coach suggests a change",
                   f"{title}. {reason}"[:240], {"suggestion_id": suggestion_id}, now + SUGGESTION_DELAY)


def weekly_message(week: str, summary: str | None, suggestions: int, now: datetime) -> Message:
    if suggestions:
        tail = (" Your coach has 1 change for you to look at." if suggestions == 1
                else f" Your coach has {suggestions} changes for you to look at.")
    else:
        tail = " Your plan stays as it is for next week."
    body = ((summary or "Your coach looked at how your week went.").rstrip(".") + "." + tail).strip()
    return Message("weekly_review", f"week:{week}", "Your weekly review is ready", body[:240],
                   {"suggestions": suggestions}, now)


def plan_ready_message(plan_id: str, weeks: int, now: datetime) -> Message:
    return Message("plan_ready", f"plan:{plan_id}", "Your plan is ready",
                   f"All {weeks} weeks are written. Take a look and start when you like.",
                   {"plan_id": plan_id}, now)


# --- Database: queueing -------------------------------------------------------

def _timezone(cur, user_id) -> str | None:
    """The newest phone's zone, or None when the person has no phone
    registered (nothing to send to)."""
    cur.execute("""select timezone from notify.devices where user_id = %s
                    order by updated_at desc limit 1""", (user_id,))
    row = cur.fetchone()
    return row[0] if row else None


def queue(cur, user_id, msg: Message) -> bool:
    """Queue one message, after quiet hours and the daily motivation limit.
    Returns whether it was queued."""
    tz = _timezone(cur, user_id)
    if tz is None:
        return False
    send_after = msg.send_after if msg.kind == "plan_ready" else outside_quiet_hours(msg.send_after, tz)
    if msg.kind in MOTIVATION_KINDS:
        day = local_day(send_after, tz)
        cur.execute(
            """select 1 from notify.messages
                where user_id = %s and kind = any(%s) and status in ('queued', 'sent')
                  and (send_after at time zone %s)::date = %s limit 1""",
            (user_id, list(MOTIVATION_KINDS), str(zone(tz)), day))
        if cur.fetchone():
            return False
    cur.execute(
        """insert into notify.messages (user_id, kind, ref, title, body, data, send_after)
           values (%s, %s, %s, %s, %s, %s::jsonb, %s)
           on conflict (user_id, kind, ref) do nothing""",
        (user_id, msg.kind, msg.ref, msg.title[:80], msg.body[:240], json.dumps(msg.data), send_after))
    return cur.rowcount == 1


def queue_after_evaluate(cur, user_id, trigger: str, today: date, logs: list[LogRow],
                         planned: list[PlannedRow], stored: list[tuple[str, str, str]],
                         summary: str | None, now: datetime | None = None) -> int:
    """What a feedback.evaluate run should tell the athlete. `stored` holds
    (suggestion_id, title, reason) for the suggestions it just created."""
    now = now or datetime.now(timezone.utc)
    n = 0
    if trigger == "weekly":
        week = today.isocalendar()
        n += queue(cur, user_id, weekly_message(f"{week.year}-W{week.week:02d}", summary, len(stored), now))
        return n
    for sid, title, reason in stored[:1]:  # the newest one is enough
        n += queue(cur, user_id, suggestion_message(sid, title, reason, now))
    if trigger == "log":
        done = [l for l in logs if l.day == today and l.status in ("completed", "partial")]
        if done:
            n += queue(cur, user_id, great_work(done[-1], planned, today, now))
    return n


# --- Sending ------------------------------------------------------------------

class APNs:
    """Apple Push with a token key. One HTTP/2 connection, JWT renewed
    every 40 minutes (Apple allows 20 to 60)."""

    HOSTS = {"production": "https://api.push.apple.com", "sandbox": "https://api.sandbox.push.apple.com"}

    def __init__(self, key_pem: str, key_id: str, team_id: str, topic: str):
        import httpx  # worker extra
        self.key_pem, self.key_id, self.team_id, self.topic = key_pem, key_id, team_id, topic
        self._client = httpx.Client(http2=True, timeout=10)
        self._jwt: tuple[float, str] | None = None
        self._lock = threading.Lock()

    @classmethod
    def from_env(cls) -> "APNs | None":
        key = os.environ.get("APNS_KEY", "").strip()
        key_id = os.environ.get("APNS_KEY_ID", "").strip()
        team = os.environ.get("APNS_TEAM_ID", "").strip()
        topic = os.environ.get("APNS_TOPIC", "").strip()
        if not (key and key_id and team and topic):
            return None
        return cls(key, key_id, team, topic)

    def _token(self) -> str:
        import jwt  # worker extra
        with self._lock:
            if self._jwt is None or time.time() - self._jwt[0] > 40 * 60:
                issued = time.time()
                token = jwt.encode({"iss": self.team_id, "iat": int(issued)}, self.key_pem,
                                   algorithm="ES256", headers={"kid": self.key_id})
                self._jwt = (issued, token)
            return self._jwt[1]

    def send(self, token: str, environment: str, payload: dict, *, priority: int = 10,
             collapse_id: str | None = None) -> tuple[int, str | None]:
        """(HTTP status, Apple's reason or None)."""
        headers = {"authorization": f"bearer {self._token()}", "apns-topic": self.topic,
                   "apns-push-type": "alert", "apns-priority": str(priority)}
        if collapse_id:
            headers["apns-collapse-id"] = collapse_id[:64]
        r = self._client.post(f"{self.HOSTS[environment]}/3/device/{token}", headers=headers, json=payload)
        if r.status_code == 200:
            return 200, None
        try:
            reason = r.json().get("reason")
        except ValueError:
            reason = r.text[:100]
        return r.status_code, reason


# Apple says these tokens will never work again: forget them.
DEAD_TOKEN_REASONS = {"BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"}

_apns: APNs | None = None
_apns_loaded = False


def default_sender() -> "APNs | None":
    global _apns, _apns_loaded
    if not _apns_loaded:
        _apns_loaded = True
        try:
            _apns = APNs.from_env()
        except Exception as exc:  # missing extra, bad key
            log("ERROR", f"APNs is not usable: {type(exc).__name__}: {exc}"[:300])
            _apns = None
        if _apns is None:
            log("WARNING", "Push notifications are off: APNS_KEY, APNS_KEY_ID, APNS_TEAM_ID or APNS_TOPIC is missing")
    return _apns


# Keys a push may carry to the app: which suggestion or plan, or for social pushes
# which screen and person or invite to open. Nothing else leaves the server.
PAYLOAD_KEYS = {"suggestion_id", "plan_id", "screen", "user_id", "invite_id", "log_id"}


def payload(kind: str, title: str, body: str, data: dict) -> dict:
    return {"aps": {"alert": {"title": title, "body": body}, "sound": "default", "thread-id": kind},
            "kind": kind, **{k: v for k, v in data.items() if k in PAYLOAD_KEYS}}


_DEFAULT = object()


def send_due(conn, sender=_DEFAULT, limit: int = 50, now: datetime | None = None) -> int:
    """Send the queued messages that are due. Called on every drain.
    sender=None means APNs is not set up."""
    sender = default_sender() if sender is _DEFAULT else sender
    sent = 0
    with conn.transaction(), conn.cursor() as cur:
        cur.execute(
            """select m.id, m.user_id, m.kind, m.title, m.body, m.data from notify.messages m
                where m.status = 'queued' and m.send_after <= coalesce(%s, now())
                order by m.send_after limit %s for update skip locked""", (now, limit))
        due = cur.fetchall()
        for mid, user_id, kind, title, body, data in due:
            if sender is None:
                cur.execute("update notify.messages set status = 'skipped', error = 'apns not configured' where id = %s",
                            (mid,))
                continue
            if kind == "suggestion":
                cur.execute("""select status = 'pending' and expires_at > now() from engine.suggestions
                                where id = %s""", (data.get("suggestion_id"),))
                row = cur.fetchone()
                if not row or not row[0]:
                    cur.execute("update notify.messages set status = 'skipped', error = 'already decided' where id = %s",
                                (mid,))
                    continue
            if kind == "plan_ready":
                cur.execute("select status = 'draft' from plans.plans where id = %s", (data.get("plan_id"),))
                row = cur.fetchone()
                if not row or not row[0]:
                    cur.execute("update notify.messages set status = 'skipped', error = 'already opened' where id = %s",
                                (mid,))
                    continue
            cur.execute("select token, environment from notify.devices where user_id = %s", (user_id,))
            devices = cur.fetchall()
            ok, errors = False, []
            for token, env in devices:
                try:
                    status, reason = sender.send(token, env, payload(kind, title, body, data or {}),
                                                 priority=5 if kind in MOTIVATION_KINDS else 10,
                                                 # Social pushes are each their own
                                                 # (two kudos are two notes).
                                                 collapse_id=None if kind == "social" else kind)
                except Exception as exc:  # network: leave the token, note the error
                    status, reason = 0, f"{type(exc).__name__}"
                if status == 200:
                    ok = True
                elif reason in DEAD_TOKEN_REASONS or status == 410:
                    cur.execute("delete from notify.devices where token = %s", (token,))
                    errors.append(reason or str(status))
                else:
                    errors.append(f"{status} {reason}")
            if ok:
                sent += 1
                cur.execute("update notify.messages set status = 'sent', sent_at = now() where id = %s", (mid,))
            else:
                cur.execute("update notify.messages set status = %s, error = %s where id = %s",
                            ("failed" if devices else "skipped", ("; ".join(errors) or "no device")[:300], mid))
                if errors:
                    log("WARNING", f"Push not delivered: {'; '.join(errors)}"[:300])
    return sent
