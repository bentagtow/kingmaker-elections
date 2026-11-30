-- Per-placement contest points: a league can pay 2nd place differently from 3rd.
-- A contest_place event stores the placement in `value`; each rule names the placement it pays.

alter table public.events
  add constraint events_contest_place_value_check
  check (event_type <> 'contest_place' or (value is not null and value >= 2 and value = trunc(value)));

alter table public.scoring_rules add column placement int;

alter table public.scoring_rules
  add constraint scoring_rules_placement_check
  check (
    (event_type = 'contest_place') = (placement is not null)
    and (placement is null or (placement >= 2 and rule_kind = 'flat'))
  );

alter table public.scoring_rules drop constraint scoring_rules_league_id_event_type_key;
alter table public.scoring_rules drop constraint scoring_rules_preset_id_event_type_key;

alter table public.scoring_rules
  add constraint scoring_rules_league_rule_key unique nulls not distinct (league_id, event_type, placement);
alter table public.scoring_rules
  add constraint scoring_rules_preset_rule_key unique nulls not distinct (preset_id, event_type, placement);

create or replace view public.team_event_points
with (security_invoker = true)
as
select
  re.league_id,
  re.team_id,
  re.candidacy_id,
  e.id as event_id,
  e.event_type,
  e.occurred_at,
  case r.rule_kind
    when 'flat' then r.points
    else coalesce(o.override_value, e.value, 0) / r.unit_size * r.points
  end as points
from public.roster_entries re
join public.leagues l on l.id = re.league_id
join public.seasons s on s.id = l.season_id
join public.events e on e.candidacy_id = re.candidacy_id
left join public.league_event_overrides o on o.league_id = re.league_id and o.event_id = e.id
-- A set_value override on a contest_place event changes the placement for that league.
join public.scoring_rules r
  on r.league_id = re.league_id
  and r.event_type = e.event_type
  and (r.placement is null or r.placement = coalesce(o.override_value, e.value))
where e.review_status = 'approved'
  and e.superseded_by is null
  and e.occurred_at >= re.acquired_at
  and (re.released_at is null or e.occurred_at < re.released_at)
  and e.occurred_at < s.ends_at
  and o.action is distinct from 'exclude';
