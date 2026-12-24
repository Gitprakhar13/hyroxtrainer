-- Why a session was skipped (Prakhar 2026-12-24: history must not be lost).
-- Until now the reason lived only on the phone and was gone after signing
-- out. Kept with the session and cleared when the skip is undone.
alter table plans.sessions
  add column skip_reason text check (char_length(skip_reason) between 1 and 200);

comment on column plans.sessions.skip_reason is
  'Why the athlete skipped it, as picked in the app; null when planned or no reason was given';
