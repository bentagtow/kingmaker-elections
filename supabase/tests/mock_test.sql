-- Mock draft settings.

begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'a@example.test');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}', true);

select lives_ok($$select public.create_mock_draft(4, 3, 30, 'democrats', 3)$$, 'a mock draft accepts league settings and a draft position');
select throws_ok($$select public.create_mock_draft(4, 3, 30, 'open', 5)$$, 'P0001', 'draft position must be between 1 and 4',
  'the draft position must fit the number of teams');

reset role;
select is((select draft_slot from public.teams where user_id = '00000000-0000-0000-0000-00000000000a'), 3,
  'the player drafts from the chosen position');
select is((select count(*) || ' teams, ' || count(distinct draft_slot) || ' slots' from public.teams t
           join public.leagues l on l.id = t.league_id where l.is_mock and l.commissioner_id = '00000000-0000-0000-0000-00000000000a'), '4 teams, 4 slots',
  'CPU teams fill the other positions');
select is((select max_picks from public.league_party_requirements r join public.leagues l on l.id = r.league_id
           where l.is_mock and l.commissioner_id = '00000000-0000-0000-0000-00000000000a' and r.party_code = 'R'), 0, 'the Democrats-only preset applies');
select is((select pick_seconds from public.drafts d join public.leagues l on l.id = d.league_id where l.is_mock and l.commissioner_id = '00000000-0000-0000-0000-00000000000a'), 30,
  'the chosen pick timer applies');

select * from finish();
rollback;
