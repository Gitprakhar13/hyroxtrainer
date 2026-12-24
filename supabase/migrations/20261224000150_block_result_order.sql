-- Splits from the workout timer: which step came when, which round it was,
-- and the changeovers (roxzone) between runs and stations. Rows saved before
-- this have no position.
alter table training.block_results
  add column if not exists kind text not null default 'work' check (kind in ('work', 'changeover')),
  add column if not exists position smallint check (position >= 0),
  add column if not exists round smallint check (round >= 1);

comment on column training.block_results.kind is
  'work: a rep, set, run or station. changeover: the time between a run and a station (roxzone)';
comment on column training.block_results.position is 'Order in the workout, from 0';
comment on column training.block_results.round is 'The rep, set or round, from 1; null when there is only one';

-- This file and skip_reason first shared the number 20261224000100, and a
-- database records each number once. Whichever of the two it already has,
-- this makes sure it ends up with both.
alter table plans.sessions
  add column if not exists skip_reason text check (char_length(skip_reason) between 1 and 200);
