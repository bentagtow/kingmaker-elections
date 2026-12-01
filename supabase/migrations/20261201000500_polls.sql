-- Primary polls imported from Wikipedia's 2028 polling pages (CC BY-SA, credited by source URL),
-- and a simple polling average used to rank candidacies.

create table public.polls (
  id uuid primary key default gen_random_uuid(),
  -- Stable identity for re-imports: party, pollster, end date and population.
  poll_key text not null unique,
  race_id uuid not null references public.races (id) on delete cascade,
  party_code text not null references public.parties (code),
  pollster text not null,
  end_date date not null,
  sample_size int,
  population text,
  source_url text not null,
  imported_at timestamptz not null default now()
);

create index polls_end_date_idx on public.polls (party_code, end_date desc);

create table public.poll_results (
  poll_id uuid not null references public.polls (id) on delete cascade,
  person_id uuid not null references public.people (id) on delete cascade,
  pct numeric not null check (pct between 0 and 100),
  primary key (poll_id, person_id)
);

alter table public.polls enable row level security;
alter table public.poll_results enable row level security;
grant select on public.polls, public.poll_results to anon, authenticated;
create policy polls_read on public.polls for select to anon, authenticated using (true);
create policy poll_results_read on public.poll_results for select to anon, authenticated using (true);

-- Average of each pollster's latest poll in the last 30 days, widened to 60 days when fewer than
-- three pollsters cover the candidate. A poll that omits a candidate is skipped for them.
create view public.poll_averages
with (security_invoker = true)
as
with results as (
  select c.id as candidacy_id, p.pollster, p.end_date, r.pct
  from public.poll_results r
  join public.polls p on p.id = r.poll_id
  join public.candidacies c on c.person_id = r.person_id and c.party_code = p.party_code and c.race_id = p.race_id
  where p.end_date >= current_date - 60
),
latest as (
  select distinct on (candidacy_id, pollster) candidacy_id, pollster, end_date, pct
  from results
  order by candidacy_id, pollster, end_date desc
),
windows as (
  select
    candidacy_id,
    count(*) filter (where end_date >= current_date - 30) as polls_30,
    avg(pct) filter (where end_date >= current_date - 30) as avg_30,
    count(*) as polls_60,
    avg(pct) as avg_60
  from latest
  group by candidacy_id
)
select
  candidacy_id,
  round(case when polls_30 >= 3 then avg_30 else avg_60 end, 1) as average,
  case when polls_30 >= 3 then polls_30 else polls_60 end as polls_used,
  case when polls_30 >= 3 then 30 else 60 end as window_days
from windows;

grant select on public.poll_averages to anon, authenticated;

-- Rankings, best first: market odds, then polling average, then each person's home-party version
-- (by the curated list order), then everything else.
create or replace view public.candidacy_rankings
with (security_invoker = true)
as
with latest_odds as (
  select distinct on (candidacy_id) candidacy_id, probability
  from public.odds_snapshots
  order by candidacy_id, captured_at desc
),
tiered as (
  select
    c.id as candidacy_id,
    lo.probability,
    pa.average as poll_average,
    case
      when lo.probability is not null then 1
      when pa.average is not null then 2
      when c.party_code = p.home_party then 3
      else 4
    end as tier,
    c.manual_rank,
    p.full_name,
    c.party_code
  from public.candidacies c
  join public.people p on p.id = c.person_id
  left join latest_odds lo on lo.candidacy_id = c.id
  left join public.poll_averages pa on pa.candidacy_id = c.id
  where c.status not in ('eliminated', 'withdrawn', 'lost')
)
select
  candidacy_id,
  probability,
  tier,
  row_number() over (
    order by tier, probability desc nulls last, poll_average desc nulls last, manual_rank nulls last, full_name, party_code
  ) as default_rank,
  poll_average
from tiered;
