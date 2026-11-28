# Training Engine

Python package (`hyrox_engine`) that turns a goal and an athlete's intake
into a plan, following the plan rules doc. Pure functions, no I/O and no
dependencies, so job workers can call it and tests run in milliseconds.

| Module | What it does |
| --- | --- |
| `targets.py` | Goal-time model: splits a goal into 8 run, 8 station and Roxzone targets. Uses the athlete's past race splits when given, tier defaults otherwise. Runs fade from x0.96 to x1.04. |
| `prediction.py` | Predicted finish from benchmarks (fresh 1 km + 25 s/km race penalty, station tests or share-based estimates) and the gap per segment. |
| `skeleton.py` | Weeks to race, base/build/peak/taper phases, deload every 4th week, taper, volume multipliers within the tier's weekly cap. |
| `templates.py` | Weekly shape (3 endurance + 2 strength, one Hyrox-format session once the base is in) and session blocks with paces and station weights. Injuries swap movements; conditions cap RPE. |
| `coaching.py` | The coach layer: what each station depends on (for example, the row needs hip drive, back and core), weak stations ranked from past splits or station tests against typical shares, and the lifts and accessories that build each need. Strength days use slots: a main squat or hinge, a pull, a press, two accessories for the weakest stations, and a core and grip finisher. Lifts rotate every 3 weeks. |
| `validator.py` | Guardrails every plan must pass: load rise cap, taper and deload lighter, avoided movements, intensity cap, no strength with hard running on one day, session length, days per week. |
| `generator.py` | Targets, skeleton, optional AI personaliser (validated, 2 retries), template fallback. |
| `feedback.py` | Activity feedback loop, pure logic: turns logs, planned sessions and daily body signals into an AthleteState (load, readiness, adherence, RPE vs target, endurance trend, pain flags), then runs the adjustment rules S1, S2, W1, A1, A2, P1, W2 and the program-change rules PC-risk, PC-build, PC-stall. Every rule makes a suggestion; nothing applies without the athlete's accept. Thresholds in `FeedbackConfig`, overridable by `engine.rule_config`. |
| `program.py` | Rebuilds the weeks ahead of a plan from its stored request with a volume factor or a new days-per-week, keeping phases, deloads and taper; validated as a whole. |
| `feedback_db.py` | The `feedback.evaluate` and `suggestion.apply` jobs, and the weekly review schedule (Sunday 6 PM US Eastern, queued on every drain). |
| `worker.py` | Job worker: claims `plan.generate`, `feedback.evaluate` and `suggestion.apply` jobs from `ops.jobs`, retries with backoff, marks bad requests dead. Needs `pip install ".[worker]"`. |
| `config.py` | Every [Guess] threshold, versioned, for coach review. |

```sh
cd engine
python -m pytest                                    # tests
python -m hyrox_engine targets 5400 racer           # segment targets for a 1:30 goal
python -m hyrox_engine generate < request.json      # full plan as JSON
DATABASE_URL=... python -m hyrox_engine worker      # process queued jobs (--once to drain and exit)
```

Example request:

```json
{"start_date": "2026-11-30", "tier": "racer", "goal_type": "target", "goal_seconds": 5400,
 "race_date": "2027-03-13", "days_per_week": 5, "benchmarks": {"one_km_s": 240},
 "constraints": {"avoid_body_areas": ["knees"], "intensity_cap": null}}
```

## The AI coach (Gemini)

Gemini 3.5 Flash on Vertex AI (global; this project has no access to the 2.x models) writes plans and coaching changes; the rules
check its work and stay as the fallback.

- `ai_planner.py`: plan in two steps (outline of every week, then the
  sessions' descriptions and steps four weeks per call, in parallel). The
  output fills the same plan records the app shows (description in
  `rationale`, steps as blocks). Guardrail breaks go back to Gemini with the
  problems listed; the rule plan is used if it still fails.
- `coach.py`: the weekly review on the Sunday `feedback.evaluate` job. At most
  two suggestions (swap, scale or rebuild ahead), within the tier's limits;
  pain and red-readiness rule suggestions are always kept.
- `context.py`: what the coach sees beyond the intake: recent training and,
  with the health sync consent, daily health summaries. No name, email or ids.
- `progression.py` + `validator.py`: running level (beginner, novice,
  runner) and the guardrails every plan must pass.
- `gemini.py`: the Vertex AI client (no API key; the Cloud Run service
  account signs in). `GEMINI_MODEL`, `GEMINI_LOCATION`, `GEMINI_PROJECT`;
  `GEMINI_DISABLED=1` turns the AI off (rule plans only).
