-- Scheduled data jobs. Each job is an Edge Function that a pg_cron schedule calls through pg_net.
-- The function URL base and a secret key live in Vault as `project_url` and `secret_key`
-- (set once per environment; see README). Without them, scheduled calls fail and log nothing.

create extension if not exists pg_net;

-- One row per job run, so automated imports can be checked and trusted.
create table public.job_runs (
  id uuid primary key default gen_random_uuid(),
  job text not null,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  status text not null default 'running' check (status in ('running', 'succeeded', 'failed')),
  details jsonb not null default '{}'
);

create index job_runs_job_idx on public.job_runs (job, started_at desc);

-- Admins can read the log; only jobs (with the secret key) write it.
alter table public.job_runs enable row level security;
revoke all on public.job_runs from anon, authenticated;
grant select on public.job_runs to authenticated;
create policy job_runs_admin_read on public.job_runs for select to authenticated using (public.is_admin());

-- Calls an Edge Function with the secret key from Vault.
create function public.invoke_job(p_function text)
returns bigint
language sql
security definer
set search_path = ''
as $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/' || p_function,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'secret_key')
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 120000
  );
$$;

revoke execute on function public.invoke_job(text) from public, anon, authenticated;

-- Primary polls change a few times a week; once a day is plenty. 11:00 UTC is early morning in the US.
select cron.schedule('import-polls-daily', '0 11 * * *', $$select public.invoke_job('import-polls')$$);
