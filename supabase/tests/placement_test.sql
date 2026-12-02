-- Per-placement contest scoring.

begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'a@example.test');

create temp table fixture as
select c.id as vance, (select id from public.positions where code = 'PRES') as pres
from public.candidacies c
join public.people p on p.id = c.person_id
where p.full_name = 'JD Vance' and c.party_code = 'R';

insert into public.leagues (id, name, commissioner_id, season_id, max_teams, status)
select '10000000-0000-0000-0000-000000000001', 'Test', '00000000-0000-0000-0000-00000000000a', id, 4, 'active'
from public.seasons where phase = 'full_cycle';
insert into public.teams (id, league_id, user_id, name)
values ('20000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'A');
insert into public.roster_entries (league_id, team_id, candidacy_id, position_id, acquired_at)
select '10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-00000000000a', vance, pres, '2027-03-01' from fixture;
insert into public.scoring_rules (league_id, event_type, rule_kind, points, placement) values
  ('10000000-0000-0000-0000-000000000001', 'contest_place', 'flat', 5, 2),
  ('10000000-0000-0000-0000-000000000001', 'contest_place', 'flat', 2, 3),
  ('10000000-0000-0000-0000-000000000001', 'contest_win', 'flat', 10, null);
insert into public.events (candidacy_id, event_type, value, occurred_at, source, review_status)
select vance, 'contest_place', 2, '2028-02-01'::timestamptz, 'admin', 'approved' from fixture
union all select vance, 'contest_place', 3, '2028-02-08', 'admin', 'approved' from fixture
union all select vance, 'contest_place', 4, '2028-02-15', 'admin', 'approved' from fixture
union all select vance, 'contest_win', null, '2028-02-22', 'admin', 'approved' from fixture;

select results_eq(
  $$select event_type, points from public.team_event_points where team_id = '20000000-0000-0000-0000-00000000000a' order by occurred_at$$,
  $$values ('contest_place', 5::numeric), ('contest_place', 2::numeric), ('contest_win', 10::numeric)$$,
  'each placement scores its own rule, and unpaid placements score nothing');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 17::numeric, 'placements add up in the total');

select throws_ok(
  $$insert into public.scoring_rules (league_id, event_type, rule_kind, points, placement)
    values ('10000000-0000-0000-0000-000000000001', 'contest_place', 'flat', 9, 2)$$,
  '23505', null, 'a placement can have only one rule per league');
select throws_ok(
  $$insert into public.scoring_rules (league_id, event_type, rule_kind, points)
    values ('10000000-0000-0000-0000-000000000001', 'contest_place', 'flat', 9)$$,
  '23514', null, 'a placement rule must name its placement');
select throws_ok(
  $$insert into public.scoring_rules (league_id, event_type, rule_kind, points, unit_size, placement)
    values ('10000000-0000-0000-0000-000000000001', 'contest_place', 'per_unit', 1, 1, 4)$$,
  '23514', null, 'placement rules are flat only');
select throws_ok(
  $$insert into public.scoring_rules (league_id, event_type, rule_kind, points)
    values ('10000000-0000-0000-0000-000000000001', 'contest_win', 'flat', 1)$$,
  '23505', null, 'other event types still allow one rule per league');
select throws_ok(
  $$insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
    select vance, 'contest_place', '2028-03-01', 'admin', 'approved' from fixture$$,
  '23514', null, 'a placement event must carry its placement');

insert into public.league_event_overrides (league_id, event_id, action, override_value, reason)
select '10000000-0000-0000-0000-000000000001', id, 'set_value', 2, 'test'
from public.events where event_type = 'contest_place' and value = 3;
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 20::numeric,
  'a set_value override changes the placement for the league');

select * from finish();
rollback;
