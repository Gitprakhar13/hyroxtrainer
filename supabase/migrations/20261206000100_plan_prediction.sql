-- A prediction that can change after the plan is built (a new 5 km time
-- from Progress or Profile). plan_versions is append-only, so the latest
-- prediction lives on the plan; the API falls back to version 1's.
alter table plans.plans add column prediction jsonb;

comment on column plans.plans.prediction is
  'Latest race prediction (engine Prediction.to_dict), set by the plan.benchmark job; null means use plan_versions v1 snapshot';
