-- Access rules and scoring, checked as each kind of user.
-- Users: a = commissioner, b = league member, c = outsider, d = app admin.

begin;
create extension if not exists pgtap with schema extensions;
select plan(38);

-- Setup, as the database owner.
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('00000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('00000000-0000-0000-0000-00000000000c', 'c@example.test'),
  ('00000000-0000-0000-0000-00000000000d', 'd@example.test');
update public.profiles set is_admin = true where id = '00000000-0000-0000-0000-00000000000d';

create temp table fixture as
select c.id as vance, (select id from public.positions where code = 'PRES') as pres
from public.candidacies c
join public.people p on p.id = c.person_id
where p.full_name = 'JD Vance' and c.party_code = 'R';
grant select on fixture to anon, authenticated;

insert into public.leagues (id, name, commissioner_id, season_id, max_teams, status)
select '10000000-0000-0000-0000-000000000001', 'Test', '00000000-0000-0000-0000-00000000000a', id, 4, 'active'
from public.seasons where phase = 'full_cycle';
insert into public.teams (id, league_id, user_id, name) values
  ('20000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'A'),
  ('20000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'B');
insert into public.drafts (league_id, status, completed_at)
values ('10000000-0000-0000-0000-000000000001', 'complete', '2027-03-01');
insert into public.roster_entries (league_id, team_id, candidacy_id, position_id, acquired_at)
select '10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-00000000000a', vance, pres, '2027-03-01' from fixture;
insert into public.scoring_rules (league_id, event_type, rule_kind, points, unit_size) values
  ('10000000-0000-0000-0000-000000000001', 'declared', 'flat', 10, null),
  ('10000000-0000-0000-0000-000000000001', 'delegates_won', 'per_unit', 1, 1);
insert into public.events (id, candidacy_id, event_type, value, occurred_at, source, review_status)
select '30000000-0000-0000-0000-000000000001'::uuid, vance, 'declared', null::numeric, '2027-01-01'::timestamptz, 'admin', 'approved' from fixture
union all
select '30000000-0000-0000-0000-000000000002'::uuid, vance, 'delegates_won', 9, '2028-02-01', 'admin', 'approved' from fixture;

select is((select status from public.candidacies where id = (select vance from fixture)), 'declared',
  'an approved declared event sets the cached status');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 9::numeric,
  'events before the draft finishes do not score');

-- Commissioner.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}', true);

select lives_ok(
  $$update public.scoring_rules set points = 2
    where league_id = '10000000-0000-0000-0000-000000000001' and event_type = 'delegates_won'$$,
  'commissioner can change scoring after the draft');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 18::numeric,
  'a rule change rescores the season');
select ok(exists (
  select 1 from public.league_activity
  where activity_type = 'rule_changed' and actor_id = '00000000-0000-0000-0000-00000000000a'),
  'the rule change is posted to the activity board');

update public.leagues set max_teams = 8 where id = '10000000-0000-0000-0000-000000000001';
select is((select max_teams from public.leagues where id = '10000000-0000-0000-0000-000000000001'), 4,
  'league settings are locked after the draft starts');

select throws_ok(
  $$update public.candidacies set status = 'won' where id = (select vance from fixture)$$,
  '42501', null, 'commissioner cannot write cached status');
select throws_ok(
  $$insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
    select vance, 'general_won', now(), 'admin', 'approved' from fixture$$,
  '42501', null, 'commissioner cannot record events');
select throws_ok(
  $$update public.leagues set status = 'complete' where id = '10000000-0000-0000-0000-000000000001'$$,
  '42501', null, 'commissioner cannot change league status directly');
select throws_ok(
  $$insert into public.roster_entries (league_id, team_id, candidacy_id, position_id, acquired_at)
    select '10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-00000000000b', vance, pres, now() from fixture$$,
  '42501', null, 'rosters cannot be written directly');

select lives_ok(
  $$insert into public.league_event_overrides (league_id, event_id, action, reason, created_by)
    values ('10000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000002', 'exclude', 'test',
            '00000000-0000-0000-0000-00000000000a')$$,
  'commissioner can exclude an event for the league');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 0::numeric,
  'an excluded event stops scoring');
select ok(exists (select 1 from public.league_activity where activity_type = 'event_overridden'),
  'the override is posted to the activity board');

select lives_ok(
  $$insert into public.league_score_adjustments (league_id, team_id, points, reason, created_by)
    values ('10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-00000000000a', 5, 'test',
            '00000000-0000-0000-0000-00000000000a')$$,
  'commissioner can adjust a team''s points');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 5::numeric,
  'adjustments add to the team total');

-- League member.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}', true);

select is((select count(*) from public.leagues), 1::bigint, 'member sees their league');
select is((select count(*) from public.teams), 2::bigint, 'member sees the league''s teams');
select is((select count(*) from public.profiles), 2::bigint, 'member sees league-mates'' profiles');
select throws_ok(
  $$update public.profiles set is_admin = true where id = '00000000-0000-0000-0000-00000000000b'$$,
  '42501', null, 'member cannot make themselves admin');
select throws_ok(
  $$select public.set_admin('00000000-0000-0000-0000-00000000000b', true)$$,
  'P0001', 'only admins can change admin status', 'member cannot call set_admin');

update public.scoring_rules set points = 99 where league_id = '10000000-0000-0000-0000-000000000001';
select is((select points from public.scoring_rules
           where league_id = '10000000-0000-0000-0000-000000000001' and event_type = 'delegates_won'), 2::numeric,
  'member cannot change scoring rules');

-- Outsider.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000c","role":"authenticated"}', true);

select is((select count(*) from public.leagues), 0::bigint, 'outsider cannot see the league');
select is((select count(*) from public.roster_entries), 0::bigint, 'outsider cannot see rosters');
select is((select count(*) from public.league_activity), 0::bigint, 'outsider cannot see the activity board');
select is((select count(*) from public.team_scores), 0::bigint, 'outsider cannot see scores');
select throws_ok(
  $$insert into public.teams (league_id, user_id, name)
    values ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000c', 'x')$$,
  '42501', null, 'outsider cannot join by inserting a team');
select is((select open_seats from public.league_preview(
           (select invite_code from public.leagues where id = '10000000-0000-0000-0000-000000000001'))), null::int,
  'outsider cannot read the invite code to preview');

-- Wildcard picks stay inside the leagues that unlocked them.
reset role;
insert into public.people (id, full_name) values ('40000000-0000-0000-0000-000000000001', 'Wildcard Person');
insert into public.candidacies (id, person_id, race_id, party_code, is_public)
select '50000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', id, 'D', false
from public.races where name = '2028 President';
insert into public.league_candidacies (league_id, candidacy_id)
values ('10000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001');
create temp table invite as select invite_code from public.leagues where id = '10000000-0000-0000-0000-000000000001';
grant select on invite to authenticated;
create temp table public_count as select count(*) as n from public.candidacies where is_public;
grant select on public_count to anon;

set local role authenticated;
select is((select league_name from public.league_preview((select invite_code from invite))), 'Test',
  'a valid invite code previews the league');
select is((select count(*) from public.people where full_name = 'Wildcard Person'), 0::bigint,
  'outsider cannot see a wildcard pick');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}', true);
select is((select count(*) from public.people where full_name = 'Wildcard Person'), 1::bigint,
  'member sees their league''s wildcard pick');

-- Logged out.
set local role anon;
select set_config('request.jwt.claims', '', true);
select is((select count(*) from public.candidacies), (select n from public_count),
  'logged-out users see public candidacies only, not wildcard picks');
select throws_ok($$select count(*) from public.leagues$$, '42501', null, 'logged-out users cannot read leagues');

-- App admin.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000d","role":"authenticated"}', true);

select throws_ok(
  $$update public.candidacies set status = 'won' where id = (select vance from fixture)$$,
  '42501', null, 'even admins cannot write cached status');

insert into public.events (candidacy_id, event_type, occurred_at, source, review_status)
select vance, 'withdrew', '2028-03-01', 'admin', 'approved' from fixture;
select is((select status from public.candidacies where id = (select vance from fixture)), 'withdrawn',
  'a withdrew event marks the candidacy withdrawn');

update public.events set superseded_by = '30000000-0000-0000-0000-000000000001'
where event_type = 'withdrew' and candidacy_id = (select vance from fixture);
select is((select status from public.candidacies where id = (select vance from fixture)), 'declared',
  'superseding the withdrew event restores the status');

select throws_ok(
  $$delete from public.events where id = '30000000-0000-0000-0000-000000000001'$$,
  '42501', null, 'events are never deleted');

insert into public.events (candidacy_id, event_type, value, occurred_at, source, review_status)
select vance, 'delegates_won', 3, '2028-02-01', 'admin', 'approved' from fixture;
update public.events
set superseded_by = (select id from public.events where event_type = 'delegates_won' and value = 3)
where id = '30000000-0000-0000-0000-000000000002';
select ok(exists (select 1 from public.league_activity where activity_type = 'override_lapsed'),
  'correcting an overridden event lapses the override');
select is((select total_points from public.team_scores where team_id = '20000000-0000-0000-0000-00000000000a'), 11::numeric,
  'the corrected event scores (3 delegates x 2 + 5 adjustment)');

select * from finish();
rollback;
