from datetime import date, datetime, timedelta, timezone

from hyrox_engine.feedback import LogRow, PlannedRow
from hyrox_engine.notify import (great_work, outside_quiet_hours, payload, streak, suggestion_message,
                                 week_progress, weekly_message)

NY = "America/New_York"
SUNDAY = date(2027, 1, 10)


def p(day, done=True, typ="easy_run"):
    return PlannedRow(f"s{day}", day, typ, 40, 4, done=done)


def utc(y, m, d, h, mi=0):
    return datetime(y, m, d, h, mi, tzinfo=timezone.utc)


def test_quiet_hours_wait_until_8_am_local():
    # 14:00 UTC = 9 AM New York: send now.
    assert outside_quiet_hours(utc(2027, 1, 12, 14), NY) == utc(2027, 1, 12, 14)
    # 03:00 UTC = 10 PM the evening before: wait until 8 AM (13:00 UTC).
    assert outside_quiet_hours(utc(2027, 1, 12, 3), NY) == utc(2027, 1, 12, 13)
    # 11:00 UTC = 6 AM: the same morning at 8.
    assert outside_quiet_hours(utc(2027, 1, 12, 11), NY) == utc(2027, 1, 12, 13)
    # A bad zone falls back to New York instead of failing.
    assert outside_quiet_hours(utc(2027, 1, 12, 3), "Not/AZone") == utc(2027, 1, 12, 13)


def test_streak_counts_planned_sessions_done_in_a_row():
    d = lambda n: SUNDAY + timedelta(days=n)  # noqa: E731
    rows = [p(d(-6), False), p(d(-5)), p(d(-4), typ="rest", done=False), p(d(-3)), p(d(-1)), p(d(0), False)]
    # Today isn't done yet (it still can be); the rest day doesn't break it.
    assert streak(rows, SUNDAY) == 3
    assert streak([p(d(-2)), p(d(-1)), p(d(0))], SUNDAY) == 3


def test_week_progress_is_monday_to_sunday():
    monday = SUNDAY - timedelta(days=6)
    rows = [p(monday), p(monday + timedelta(days=2), False), p(SUNDAY), p(SUNDAY + timedelta(days=1))]
    assert week_progress(rows, SUNDAY) == (2, 3)


def test_great_work_wording():
    now = utc(2027, 1, 10, 15)
    monday = SUNDAY - timedelta(days=6)
    log = LogRow(SUNDAY, "completed", 45, 6, kind="run")
    two_of_four = [p(monday), p(monday + timedelta(days=2), False), p(monday + timedelta(days=4), False), p(SUNDAY)]
    m = great_work(log, two_of_four, SUNDAY, now)
    assert m.kind == "great_work" and m.title == "Great work today"
    assert m.body == "45-minute run in the bank. 2 of 4 sessions done this week, 2 to go."
    assert m.send_after == now + timedelta(minutes=45) and m.ref == "day:2027-01-10"
    done = great_work(log, [p(monday), p(SUNDAY)], SUNDAY, now)
    assert done.title == "Week complete"
    three = great_work(log, [p(SUNDAY - timedelta(days=i)) for i in range(3)], SUNDAY, now)
    assert three.kind == "streak" and three.title == "3 sessions in a row"


def test_suggestion_and_weekly_messages():
    now = utc(2027, 1, 10, 23)
    s = suggestion_message("abc", "Ease today's session", "Your recovery is a little low today.", now)
    assert s.body.startswith("Ease today's session. Your recovery") and s.send_after == now + timedelta(minutes=30)
    w = weekly_message("2027-W01", "Solid week, HRV steady.", 1, now)
    assert w.body == "Solid week, HRV steady. Your coach has 1 change for you to look at."
    assert weekly_message("2027-W01", None, 0, now).body.endswith("Your plan stays as it is for next week.")
    assert len(weekly_message("w", "x" * 400, 2, now).body) <= 240


def test_payload_carries_only_the_suggestion_id():
    body = payload("suggestion", "T", "B", {"suggestion_id": "abc", "streak": 3})
    assert body == {"aps": {"alert": {"title": "T", "body": "B"}, "sound": "default", "thread-id": "suggestion"},
                    "kind": "suggestion", "suggestion_id": "abc"}


def test_social_payload_carries_where_to_open_but_nothing_private():
    body = payload("social", "Kudos", "Sam gave you kudos", {"screen": "feed", "log_id": "l1", "rpe": 9, "notes": "x"})
    assert body["kind"] == "social" and body["screen"] == "feed" and body["log_id"] == "l1"
    assert "rpe" not in body and "notes" not in body
