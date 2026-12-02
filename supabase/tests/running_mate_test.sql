-- Running mates keep scoring on the drafted candidacy after losing the nomination.

begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'a@example.test');

create temp table fixture as
select c.id as shapiro, (select id from public.positions where code = 'PRES') as pres
from public.candidacies c
join public.people p on p.id = c.person_id
where p.full_name = 'Josh Shapiro' and c.party_code = 'D';

insert into public.leagues (id, name, commissioner_id, season_id, max_teams, status)
select '10000000-0000-0000-0000-000000000001', 'Test', '00000000-0000-0000-0000-00000000000a', id, 4, 'active'
from public.seasons where phase = 'full_cycle';
insert into public.teams (id, league_id, user_id, name)
values ('20000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'A');
insert into public.roster_entries (league_id, team_id, candidacy_id, position_id, acquired_at)
select '10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-00000000000a', shapiro, pres, '2027-03-01' from fixture;
insert into public.scoring_rules (league_id, event_type, rule_kind, points) values
  ('10000000-0000-0000-0000-000000000001', 'running_mate_selected', 'flat', 20),
  ('10000000-0000-0000-0000-000000000001', 'running_mate_won', 'flat', 50);

insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
select shapiro, 'declared', '2027-05-01'::timestamptz, 'admin', 'approved' from fixture
union all select shapiro, 'eliminated', '2028-04-01', 'admin', 'approved' from fixture;
select is((select status from public.candidacies where id = (select shapiro from fixture)), 'eliminated',
  'losing the nomination eliminates the candidacy');
select isnt((select ended_at from public.candidacies where id = (select shapiro from fixture)), null,
  'elimination sets ended_at');

insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
select shapiro, 'running_mate_selected', '2028-07-20', 'admin', 'approved' from fixture;
select is((select status from public.candidacies where id = (select shapiro from fixture)), 'running_mate',
  'a running mate selection brings the candidacy back');
select is((select ended_at from public.candidacies where id = (select shapiro from fixture)), null,
  'a running mate is active again');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 20::numeric, 'the selection scores');

savepoint before_result;
insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
select shapiro, 'running_mate_won', '2028-11-07', 'admin', 'approved' from fixture;
select is((select status from public.candidacies where id = (select shapiro from fixture)), 'won',
  'winning as running mate marks the candidacy won');
select isnt((select ended_at from public.candidacies where id = (select shapiro from fixture)), null,
  'the race is over after the general');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 70::numeric, 'the ticket win scores');
rollback to before_result;

insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
select shapiro, 'general_lost', '2028-11-07', 'admin', 'approved' from fixture;
select is((select status from public.candidacies where id = (select shapiro from fixture)), 'lost',
  'a ticket loss marks the running mate lost');

select * from finish();
rollback;
