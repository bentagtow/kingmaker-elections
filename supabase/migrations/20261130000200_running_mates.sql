-- Running mates. A person picked as running mate keeps scoring on the candidacy that was drafted,
-- even after losing the nomination. Running mates earn no survival points.

insert into public.event_types (code, name, unit) values
  ('running_mate_selected', 'Selected as running mate', null),
  ('running_mate_won', 'Won the general as running mate', null);

alter table public.candidacies drop constraint candidacies_status_check;
alter table public.candidacies add constraint candidacies_status_check check (
  status in ('speculative', 'declared', 'nominee', 'running_mate', 'won', 'lost', 'eliminated', 'withdrawn')
);

-- Same as before, plus the two running-mate events. The latest status event wins, so a selection
-- after an elimination brings the candidacy back.
create or replace function public.refresh_candidacy_status(p_candidacy_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  latest record;
  first_declared timestamptz;
begin
  select min(occurred_at) into first_declared
  from public.events
  where candidacy_id = p_candidacy_id
    and event_type = 'declared'
    and review_status = 'approved'
    and superseded_by is null;

  select event_type, occurred_at into latest
  from public.events
  where candidacy_id = p_candidacy_id
    and event_type in (
      'declared', 'nomination_won', 'running_mate_selected', 'general_won', 'running_mate_won',
      'general_lost', 'withdrew', 'eliminated'
    )
    and review_status = 'approved'
    and superseded_by is null
  order by occurred_at desc, created_at desc
  limit 1;

  update public.candidacies
  set
    declared_at = first_declared,
    status = case latest.event_type
      when 'declared' then 'declared'
      when 'nomination_won' then 'nominee'
      when 'running_mate_selected' then 'running_mate'
      when 'general_won' then 'won'
      when 'running_mate_won' then 'won'
      when 'general_lost' then 'lost'
      when 'withdrew' then 'withdrawn'
      when 'eliminated' then 'eliminated'
      else 'speculative'
    end,
    ended_at = case
      when latest.event_type in ('general_won', 'running_mate_won', 'general_lost', 'withdrew', 'eliminated')
        then latest.occurred_at
    end
  where id = p_candidacy_id;
end;
$$;

revoke execute on function public.refresh_candidacy_status(uuid) from public, anon, authenticated;
