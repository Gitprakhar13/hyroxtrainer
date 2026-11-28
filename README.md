# HyroxTrainer

iOS app for Hyrox training: build a plan, track progress, get suggested plan
changes toward your goal, and train with friends.

## Repository layout

| Path | What it is |
| --- | --- |
| `ios/` | SwiftUI app (iOS 17+). `project.yml` generates the Xcode project with XcodeGen. |
| `ios/Packages/HyroxKit` | App code as a Swift package: `DesignSystem`, `HyroxCore`, `AuthKit`, `AppFeature`. |
| `engine/` | Training Engine (Python): goal-time model, plan generation, guardrails, prediction. |
| `supabase/` | Supabase config and Postgres migrations (one schema per backend module). |
| `scripts/test-db.sh` | Applies all migrations to a throwaway Postgres and runs the SQL tests. |
| `docs/setup.md` | Step-by-step setup: Supabase, Sign in with Apple, Google, running the app. |

## Quick start

```sh
brew install xcodegen supabase/tap/supabase
cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig   # then fill it in
cd ios && xcodegen && open HyroxTrainer.xcodeproj
```

The app runs without any settings: you can explore the sample plan, and the
Profile tab says what is missing for sign-in. See [docs/setup.md](docs/setup.md)
for the full setup.

## Tests

```sh
scripts/test-db.sh                                  # database (needs Postgres 15+ locally, or DATABASE_URL)
cd engine && python -m pytest                       # training engine
cd ios/Packages/HyroxKit && swift test              # app logic (macOS with Xcode)
```

## Build order

This follows the five steps in the architecture doc. Steps 1 and 2 are built.
Step 3 (devices and adaptation) has its server side: daily health metrics
upload, the athlete state, the adjustment rules, program-change suggestions
and applying accepted ones (`engine/hyrox_engine/feedback.py`).
