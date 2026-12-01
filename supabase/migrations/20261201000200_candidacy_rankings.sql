-- Default draft rankings, used by CPU teams, autodraft and the draft room.
-- Best first: candidacies with market odds (highest probability first), then each person's
-- home-party version, then everything else. Ended candidacies are left out.

create view public.candidacy_rankings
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
    case
      when lo.probability is not null then 1
      when c.party_code = p.home_party then 2
      else 3
    end as tier,
    c.manual_rank,
    p.full_name,
    c.party_code
  from public.candidacies c
  join public.people p on p.id = c.person_id
  left join latest_odds lo on lo.candidacy_id = c.id
  where c.status not in ('eliminated', 'withdrawn', 'lost')
)
select
  candidacy_id,
  probability,
  tier,
  row_number() over (
    order by tier, probability desc nulls last, manual_rank nulls last, full_name, party_code
  ) as default_rank
from tiered;

grant select on public.candidacy_rankings to anon, authenticated;
