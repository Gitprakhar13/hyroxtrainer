# Setup

You need: a Mac with Xcode 16.3 or later and its watchOS platform (Xcode >
Settings > Components, or `xcodebuild -downloadPlatform watchOS`; the iPhone app
embeds the Watch app and does not build without it), an Apple Developer account, a
Supabase account, and a Google Cloud project (for Google sign-in).

The app builds and runs with no settings at all: you can explore the sample
plan, and Profile shows what is missing. Each section below turns on one
more piece.

## 1. Tools

```sh
brew install xcodegen supabase/tap/supabase
```

## 2. Run the app (sample plan only)

```sh
cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig
cd ios
xcodegen                     # creates HyroxTrainer.xcodeproj (not committed)
open HyroxTrainer.xcodeproj
```

In `Secrets.xcconfig`, set `APPLE_TEAM_ID` (Xcode > Settings > Accounts, or
developer.apple.com > Membership) and an `APP_BUNDLE_ID` you own, such as
`com.yourname.hyroxtrainer`. Run the HyroxTrainer scheme on a simulator or
your phone.

Re-run `xcodegen` whenever `project.yml` changes or files are added.

## 3. Supabase

### Local (for development)

```sh
supabase start               # needs Docker; prints the API URL and anon key
supabase db reset            # applies supabase/migrations
```

Put the printed values in `Secrets.xcconfig`:

```
SUPABASE_URL = http:/$()/127.0.0.1:54321
SUPABASE_ANON_KEY = <anon key from supabase start>
```

A simulator reaches 127.0.0.1 on your Mac; a real phone does not (use the
hosted dev project for that).

### Hosted dev project

1. Create a project at supabase.com in a **US region** (US launch only).
2. Link and push the schema:
   ```sh
   supabase link --project-ref <project-ref>
   supabase db push --remote
   ```
3. Dashboard > Authentication > Sign In / Providers:
   - turn on **Allow anonymous sign-ins**
   - turn on **Allow manual linking** (lets a guest add Apple or Google)
   - turn off email and phone sign-up (no passwords in this app)
4. Copy Project Settings > API > Project URL and the anon (publishable)
   key into `Secrets.xcconfig` (`https:/$()/<ref>.supabase.co`).

## 4. Sign in with Apple

1. developer.apple.com > Identifiers > your App ID (same as `APP_BUNDLE_ID`):
   tick **Sign in with Apple**. Xcode's automatic signing usually does this
   for you, because `project.yml` adds the entitlement.
2. Supabase > Authentication > Providers > Apple: enable it and put your
   bundle id in **Client IDs**. Native iOS sign-in sends Apple's ID token
   straight to Supabase, so the secret key is only needed if a web sign-in
   is added later.
3. Sign in with Apple only works on a real device or a simulator signed in
   to an Apple Account.

## 5. Google Sign-In

1. Google Cloud console > APIs and Services > Credentials > Create
   credentials > OAuth client ID > **iOS**, with your bundle id.
2. Put the client id and its reversed form in `Secrets.xcconfig`:
   ```
   GOOGLE_IOS_CLIENT_ID = 1234567890-abc.apps.googleusercontent.com
   GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.1234567890-abc
   ```
3. Supabase > Authentication > Providers > Google: enable it and add the iOS
   client id under **Client IDs**. Leave **Skip nonce check** off; the app
   sends a nonce.

## How sign-in works

- First launch silently creates an anonymous Supabase user (a guest), so
  there is one user id from the start. No sign-in screen: people explore the
  sample plan first.
- "Make it mine" opens the sign-in sheet. Apple or Google is **linked** onto
  the guest, keeping the same id and data.
- If that Apple or Google account already has a HyroxTrainer account, the
  app asks before switching to it.
- The database mirrors every auth user into `identity.users` and gives them
  an empty `profile.profiles` row. Email is copied from the provider once
  and can never be changed.

## Database tests

```sh
scripts/test-db.sh                         # starts a temporary Postgres (needs pg_ctl/initdb)
DATABASE_URL=postgres://... scripts/test-db.sh   # or point it at an empty database
```

`supabase/tests/auth_stub.sql` stands in for Supabase's `auth` schema so the
migrations can be tested on plain Postgres. Never run it against Supabase.

## Core API and engine worker (local)

The app will call the Core API instead of reading the sample plan once the
iOS part of step 2 lands. To run both against the local Supabase stack:

```sh
pip install "./engine[worker]"
(cd api && npm ci)
export DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres
python -m hyrox_engine worker &                                   # engine job worker
SUPABASE_URL=http://127.0.0.1:54321 npm --prefix api run dev    # listens on :8080
```

Tests for both: `scripts/with-test-db.sh bash -c "cd engine && python -m pytest -q tests/test_worker.py && cd ../api && npm test"`.
