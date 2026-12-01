-- The polling average and its place in the rankings.

begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

delete from public.polls;

create temp table fixture as
select
  (select id from public.races where name = '2028 President') as race,
  (select id from public.people where full_name = 'Josh Shapiro') as shapiro,
  (select id from public.people where full_name = 'Andy Beshear') as beshear,
  (select c.id from public.candidacies c join public.people p on p.id = c.person_id
   where p.full_name = 'Josh Shapiro' and c.party_code = 'D') as shapiro_d,
  (select c.id from public.candidacies c join public.people p on p.id = c.person_id
   where p.full_name = 'Andy Beshear' and c.party_code = 'D') as beshear_d;

-- Shapiro: three pollsters in the last 30 days, one of them with an older poll too, plus one 45 days ago.
insert into public.polls (poll_key, race_id, party_code, pollster, end_date, source_url)
select k, race, 'D', pollster, current_date - age, 'https://example.test'
from fixture, (values
  ('a-new', 'Alpha', 5), ('a-old', 'Alpha', 20), ('b', 'Beta', 10), ('c', 'Gamma', 15), ('d', 'Delta', 45)
) as v (k, pollster, age);
insert into public.poll_results (poll_id, person_id, pct)
select p.id, f.shapiro, v.pct
from fixture f, (values ('a-new', 20), ('a-old', 50), ('b', 10), ('c', 12), ('d', 99)) as v (k, pct)
join public.polls p on p.poll_key = v.k;

-- Beshear: only in two recent polls, so the window widens to 60 days and picks up Delta.
insert into public.poll_results (poll_id, person_id, pct)
select p.id, f.beshear, v.pct
from fixture f, (values ('a-new', 4), ('b', 6), ('d', 8)) as v (k, pct)
join public.polls p on p.poll_key = v.k;

select is((select average from public.poll_averages where candidacy_id = (select shapiro_d from fixture)), 14.0,
  'the average uses each pollster''s latest poll in the last 30 days');
select is((select polls_used || '/' || window_days from public.poll_averages where candidacy_id = (select shapiro_d from fixture)),
  '3/30', 'older polls from the same pollster and polls outside the window are left out');
select is((select window_days from public.poll_averages where candidacy_id = (select beshear_d from fixture)), 60,
  'with fewer than three recent pollsters, the window widens to 60 days');
select is((select average from public.poll_averages where candidacy_id = (select beshear_d from fixture)), 6.0,
  'polls that omit a candidate are skipped, not counted as zero');
select ok(
  (select default_rank from public.candidacy_rankings where candidacy_id = (select shapiro_d from fixture))
  < (select min(default_rank) from public.candidacy_rankings where tier = 3),
  'candidacies with a polling average rank above those without');
select is((select tier from public.candidacy_rankings where candidacy_id = (select shapiro_d from fixture)), 2,
  'polled candidacies are tier 2, below market odds');

select * from finish();
rollback;
