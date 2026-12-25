# Usability KPIs

What we measure to know the app is getting easier. `ios/HyroxTrainerUITests/UsabilityKPIUITests.swift` measures the first table on every pull request (iPhone 16 simulator, a five-exercise workout) and fails when a number gets worse. When a change improves one, tighten its target there and here.

| KPI | At the review (Dec 24, 2026) | Goal |
|---|---|---|
| Exercises visible when Today opens, of 5 | 0 | 5 |
| Swipes to the last exercise on Today | 2 | 0 |
| Days of the week fully visible when Plan opens | None | 7 |
| Swipes to the last session of the week on Plan | 1 | 0 |
| Start Workout visible when Today opens, with an invite waiting | No | Yes |
| Start Workout visible at the end of Today | No | Yes |
| Taps to start today's workout | 1 | 1 |
| Taps to a session next week, from Today | 3 | 3 |
| Taps to undo a Next pressed too early in a workout | Not possible | 1 |
| Workout controls usable at once on returning to the app | No | Yes |

Checked by hand or in unit tests:

| KPI | At the review | Goal |
|---|---|---|
| Splash on a cold start | 1.5 seconds | 0.8 seconds or less |
| Splash when returning to the app | 1.3 seconds | None |
| Plan answers kept if you close the questions | None | All |
| Different designs for one exercise | 3 | 1 |
| Ways to say how a workout felt | 2 | 1 |
| Cards above the workout history on Progress | 8 | 3 |
| Controls that look tappable and do nothing | 2 | 0 |
| Screens where Move or Skip can be undone | 1 of 2 | 2 of 2 |

Asked of five people, six tasks each: 90% finished without help, 6 of 7 for ease, 80 of 100 on the System Usability Scale.
