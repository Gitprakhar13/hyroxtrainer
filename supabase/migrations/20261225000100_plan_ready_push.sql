-- "Your plan is ready": a push once a plan someone is waiting for is built.
alter table notify.messages drop constraint messages_kind_check;
alter table notify.messages add constraint messages_kind_check
  check (kind in ('suggestion', 'weekly_review', 'great_work', 'streak', 'social', 'plan_ready'));
