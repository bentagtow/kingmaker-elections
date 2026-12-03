-- Scheduled jobs: the run log is admin-only, and clients cannot trigger jobs.

begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000010b1', 'jobs-player@example.test'),
  ('00000000-0000-0000-0000-0000000010b2', 'jobs-admin@example.test');
update public.profiles set is_admin = true where id = '00000000-0000-0000-0000-0000000010b2';

insert into public.job_runs (job, status, details) values ('jobs-test', 'succeeded', '{"polls": 1}');

select is(
  (select schedule from cron.job where jobname = 'import-polls-daily'), '0 11 * * *',
  'the polls import is scheduled daily');
select ok(
  not has_function_privilege('authenticated', 'public.invoke_job(text)', 'execute')
  and not has_function_privilege('anon', 'public.invoke_job(text)', 'execute'),
  'clients cannot call invoke_job');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
select is((select count(*) from public.job_runs where job = 'jobs-test'), 0::bigint,
  'players cannot read the job log');
select throws_ok(
  $$insert into public.job_runs (job) values ('jobs-test')$$, '42501', null,
  'players cannot write to the job log');
select throws_ok(
  $$select public.invoke_job('import-polls')$$, '42501', null,
  'players cannot trigger a job');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b2","role":"authenticated"}', true);
select is((select count(*) from public.job_runs where job = 'jobs-test'), 1::bigint,
  'admins can read the job log');

set local role anon;
select set_config('request.jwt.claims', '', true);
select throws_ok(
  $$select count(*) from public.job_runs$$, '42501', null,
  'signed-out visitors cannot read the job log');

select * from finish();
rollback;
