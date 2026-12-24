-- Splits from the workout timer: which step came when, which round it was,
-- and the changeovers (roxzone) between runs and stations. Rows saved before
-- this have no position.
alter table training.block_results
  add column kind text not null default 'work' check (kind in ('work', 'changeover')),
  add column position smallint check (position >= 0),
  add column round smallint check (round >= 1);

comment on column training.block_results.kind is
  'work: a rep, set, run or station. changeover: the time between a run and a station (roxzone)';
comment on column training.block_results.position is 'Order in the workout, from 0';
comment on column training.block_results.round is 'The rep, set or round, from 1; null when there is only one';
