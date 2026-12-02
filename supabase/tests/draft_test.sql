-- Leagues and the live draft, end to end. Users: a = commissioner, b and c = friends.

begin;
create extension if not exists pgtap with schema extensions;
select plan(54);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'a@example.test'),
  ('00000000-0000-0000-0000-00000000000b', 'b@example.test'),
  ('00000000-0000-0000-0000-00000000000c', 'c@example.test');
update public.profiles set display_name = 'Ann' where id = '00000000-0000-0000-0000-00000000000a';

create temp table cand as
select p.full_name || ' ' || c.party_code as label, c.id
from public.candidacies c join public.people p on p.id = c.person_id
where (p.full_name, c.party_code) in (('JD Vance', 'R'), ('Gavin Newsom', 'D'), ('Pete Buttigieg', 'D'), ('Ted Cruz', 'R'));
create temp table ctx (name text primary key, league uuid, draft uuid, code text, token text);
grant select on cand, ctx to anon, authenticated;

create function pg_temp.refresh_ctx() returns void language sql as $$
  insert into ctx (name, league, draft, code, token)
  select l.name, l.id, d.id, l.invite_code, l.share_token
  from public.leagues l join public.drafts d on d.league_id = l.id
  where l.commissioner_id = '00000000-0000-0000-0000-00000000000a'
  on conflict (name) do update set league = excluded.league, draft = excluded.draft,
    code = excluded.code, token = excluded.token;
$$;

create function pg_temp.act_as(p_user text) returns void language sql as $$
  select set_config('request.jwt.claims',
    format('{"sub":"00000000-0000-0000-0000-00000000000%s","role":"authenticated"}', p_user), true);
$$;

-- A. Create, join, invite links.
set local role authenticated;
select pg_temp.act_as('a');
select lives_ok($$select public.create_league('Test', 2, 2, 'open', 'full_cycle', 60, 'autopick', 'shrink', false, 'A team')$$,
  'a signed-in user can create a league');

reset role;
select pg_temp.refresh_ctx();
select is((select count(*) from public.teams where league_id = (select league from ctx where name = 'Test')), 1::bigint,
  'the commissioner gets the first team');
select is((select pick_seconds from public.drafts where id = (select draft from ctx where name = 'Test')), 60,
  'the pick timer defaults to 60 seconds');

set local role authenticated;
select pg_temp.act_as('b');
select is(public.join_league((select code from ctx where name = 'Test')), 'joined', 'a friend joins with the invite code');
select is(public.join_league((select code from ctx where name = 'Test')), 'already_member', 'joining twice is harmless');
select pg_temp.act_as('c');
select throws_ok($$select public.join_league('nope')$$, 'P0001', 'invalid invite code', 'a bad code is rejected');

select pg_temp.act_as('a');
select lives_ok($$select public.reset_invite_code((select league from ctx where name = 'Test'))$$,
  'the commissioner can reset the invite link');
select pg_temp.act_as('c');
select throws_ok($$select public.join_league((select code from ctx where name = 'Test'))$$, 'P0001', 'invalid invite code',
  'the old link stops working after a reset');

select pg_temp.act_as('b');
select throws_ok($$select public.start_draft((select league from ctx where name = 'Test'))$$, 'P0001',
  'only the commissioner can start the draft', 'members cannot start the draft');

-- B. A two-person snake draft, roster of 2. Order: a then b.
select pg_temp.act_as('a');
select lives_ok($$select public.set_draft_order((select league from ctx where name = 'Test'),
  array(select id from public.teams where league_id = (select league from ctx where name = 'Test') order by user_id))$$,
  'the commissioner can set the draft order');
select lives_ok($$select public.start_draft((select league from ctx where name = 'Test'))$$, 'the commissioner starts the draft');

reset role;
select is((select status || ' ' || current_pick from public.drafts where id = (select draft from ctx where name = 'Test')),
  'live 1', 'the draft is live at pick 1');

set local role authenticated;
select pg_temp.act_as('b');
select throws_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'JD Vance R'))$$,
  'P0001', 'it is not your turn', 'you cannot pick out of turn');
select pg_temp.act_as('a');
select lives_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'JD Vance R'))$$,
  'the team on the clock can pick');
select pg_temp.act_as('b');
select throws_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'JD Vance R'))$$,
  'P0001', 'that candidacy has already been drafted', 'a candidacy can be drafted once');
select lives_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'Gavin Newsom D'))$$,
  'b picks at pick 2');

-- b is on the clock again (snake); let the timer run out.
reset role;
update public.drafts set pick_deadline = now() - interval '1 second' where id = (select draft from ctx where name = 'Test');
set local role authenticated;
select lives_ok($$select public.advance_draft((select draft from ctx where name = 'Test'))$$, 'anyone in the draft can nudge the clock');
reset role;
select is((select pick_source from public.draft_picks where draft_id = (select draft from ctx where name = 'Test') and overall_pick = 3),
  'autodraft', 'a missed pick is autodrafted');
select is((select autopilot from public.teams where user_id = '00000000-0000-0000-0000-00000000000b'), false,
  'with the default setting, one missed pick does not turn on autopilot');

set local role authenticated;
select pg_temp.act_as('a');
select public.pause_draft((select draft from ctx where name = 'Test'));
select throws_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'Ted Cruz R'))$$,
  'P0001', 'the draft is paused', 'nobody can pick while paused');
select public.resume_draft((select draft from ctx where name = 'Test'));
select lives_ok($$select public.undo_pick((select draft from ctx where name = 'Test'))$$, 'the commissioner can undo the last pick');
reset role;
select is((select current_pick from public.drafts where id = (select draft from ctx where name = 'Test')), 3,
  'undo puts the clock back on the previous pick');

set local role authenticated;
select pg_temp.act_as('b');
select lives_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'Pete Buttigieg D'))$$,
  'b re-makes pick 3');
select pg_temp.act_as('a');
select lives_ok($$select public.make_pick((select draft from ctx where name = 'Test'), (select id from cand where label = 'Ted Cruz R'))$$,
  'a makes the last pick');

reset role;
select is((select status from public.drafts where id = (select draft from ctx where name = 'Test')), 'complete',
  'the draft completes after the last pick');
select is((select count(distinct acquired_at) || ' ' || count(*) from public.roster_entries
           where league_id = (select league from ctx where name = 'Test')), '1 4',
  'all four rosters start at the same moment');
select is((select status from public.leagues where id = (select league from ctx where name = 'Test')), 'active',
  'the league becomes active');

set local role authenticated;
select pg_temp.act_as('b');
select lives_ok($$select public.leave_league((select league from ctx where name = 'Test'))$$, 'a member can leave after the draft');
reset role;
select is((select cpu_strategy from public.teams
           where league_id = (select league from ctx where name = 'Test') and user_id is null), 'chalk',
  'their team becomes a CPU team');
select is((select count(*) from public.roster_entries where league_id = (select league from ctx where name = 'Test')), 4::bigint,
  'standings stay intact');

-- C. One-person Democrats-only league, with a personal draft list.
set local role authenticated;
select pg_temp.act_as('a');
select public.create_league('Dems', 1, 2, 'democrats', 'full_cycle', 60, 'autopick', 'shrink');
reset role;
select pg_temp.refresh_ctx();
set local role authenticated;
select public.start_draft((select league from ctx where name = 'Dems'));
select throws_ok($$select public.make_pick((select draft from ctx where name = 'Dems'), (select id from cand where label = 'JD Vance R'))$$,
  'P0001', 'this league allows at most 0 R picks', 'a Democrats-only league rejects Republican picks');
select lives_ok($$select public.make_pick((select draft from ctx where name = 'Dems'), (select id from cand where label = 'Gavin Newsom D'))$$,
  'a one-person league can draft');

insert into public.draft_lists (id, owner_id, name)
values ('60000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', 'My board');
insert into public.draft_list_items (list_id, candidacy_id, rank)
select '60000000-0000-0000-0000-000000000001', id, 1 from cand where label = 'Pete Buttigieg D';
select lives_ok($$select public.set_team_draft_list(
  (select id from public.teams where league_id = (select league from ctx where name = 'Dems')),
  '60000000-0000-0000-0000-000000000001')$$, 'a player can choose a draft list for autodraft');
select pg_temp.act_as('b');
select is((select count(*) from public.draft_lists), 0::bigint, 'draft lists are private to their owner');

reset role;
update public.drafts set pick_deadline = now() - interval '1 second' where id = (select draft from ctx where name = 'Dems');
select public.advance_draft((select draft from ctx where name = 'Dems'));
select is((select candidacy_id from public.draft_picks where draft_id = (select draft from ctx where name = 'Dems') and overall_pick = 2),
  (select id from cand where label = 'Pete Buttigieg D'), 'autodraft uses the player''s draft list first');
select is((select status from public.drafts where id = (select draft from ctx where name = 'Dems')), 'complete',
  'the one-person draft completes');

-- D. Empty seats filled with CPU teams.
set local role authenticated;
select pg_temp.act_as('a');
select public.create_league('Cpus', 3, 2, 'open', 'full_cycle', 60, 'autopick', 'fill_cpu');
reset role;
select pg_temp.refresh_ctx();
set local role authenticated;
select public.start_draft((select league from ctx where name = 'Cpus'));
reset role;
select is((select count(*) filter (where cpu_strategy is not null) || ' of ' || count(*) from public.teams
           where league_id = (select league from ctx where name = 'Cpus')), '2 of 3', 'empty seats are filled with CPU teams');
do $$
begin
  for i in 1..10 loop
    update public.drafts set pick_deadline = now() - interval '1 second' where id = (select draft from ctx where name = 'Cpus');
    perform public.advance_draft((select draft from ctx where name = 'Cpus'));
  end loop;
end;
$$;
select is((select status from public.drafts where id = (select draft from ctx where name = 'Cpus')), 'complete',
  'CPU teams and autodraft finish the draft');
select is((select count(*) from public.draft_picks where draft_id = (select draft from ctx where name = 'Cpus') and pick_source = 'cpu'),
  4::bigint, 'CPU teams make their own picks');

-- E. Approve joins.
set local role authenticated;
select pg_temp.act_as('a');
select public.create_league('Approval', 4, 2, 'open', 'full_cycle', 60, 'autopick', 'fill_cpu', true);
reset role;
select pg_temp.refresh_ctx();
set local role authenticated;
select pg_temp.act_as('c');
select is(public.join_league((select code from ctx where name = 'Approval')), 'requested', 'with approval on, joining files a request');
select is((select count(*) from public.league_join_requests), 1::bigint, 'the requester can see their request');
select pg_temp.act_as('b');
select throws_ok($$select public.review_join_request((select id from public.league_join_requests limit 1), true)$$, 'P0001', null,
  'only the commissioner can review requests');
select pg_temp.act_as('a');
select lives_ok($$select public.review_join_request((select id from public.league_join_requests limit 1), true)$$,
  'the commissioner approves the request');
reset role;
select is((select count(*) from public.teams where league_id = (select league from ctx where name = 'Approval')
           and user_id = '00000000-0000-0000-0000-00000000000c'), 1::bigint, 'the approved player gets a team');
set local role authenticated;
select pg_temp.act_as('c');
select lives_ok($$select public.leave_league((select league from ctx where name = 'Approval'))$$, 'a member can leave before the draft');
reset role;
select is((select count(*) from public.teams where league_id = (select league from ctx where name = 'Approval')), 1::bigint,
  'leaving before the draft frees the seat');

-- F. Mock drafts.
set local role authenticated;
select pg_temp.act_as('a');
select lives_ok($$select public.create_mock_draft(4, 2, 60)$$, 'anyone can start a mock draft');
reset role;
insert into ctx (name, league, draft, token)
select 'Mock', l.id, d.id, l.share_token from public.leagues l join public.drafts d on d.league_id = l.id
where l.is_mock and l.commissioner_id = '00000000-0000-0000-0000-00000000000a';
select is((select d.status || ' ' || (select count(*) from public.teams t where t.league_id = l.id)
           from public.leagues l join public.drafts d on d.league_id = l.id
           where l.is_mock and l.commissioner_id = '00000000-0000-0000-0000-00000000000a'), 'live 4',
  'a mock draft starts right away against CPU teams');
set local role anon;
select set_config('request.jwt.claims', '', true);
select is(jsonb_array_length(public.get_shared_mock((select token from ctx where name = 'Mock')) -> 'teams'), 4,
  'a shared mock link shows the teams without signing in');

-- G. Commissioner leaving and permission checks.
set local role authenticated;
select pg_temp.act_as('a');
select lives_ok($$select public.leave_league((select league from ctx where name = 'Approval'))$$,
  'the commissioner can leave a league nobody else has joined');
reset role;
select is((select count(*) from public.leagues where id = (select league from ctx where name = 'Approval')), 0::bigint,
  'an empty league is removed');
set local role authenticated;
select pg_temp.act_as('b');
select throws_ok($$select public.pause_draft((select draft from ctx where name = 'Mock'))$$, 'P0001',
  'only the commissioner can pause the draft', 'members cannot pause someone else''s draft');
set local role anon;
select throws_ok($$select public.create_league('x', 2, 2)$$, '42501', null, 'logged-out users cannot create leagues');
set local role authenticated;
select throws_ok($$select public.record_pick(null, null, null, 'human')$$, '42501', null, 'internal draft helpers are not callable');

select * from finish();
rollback;
