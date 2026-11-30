-- The live snake draft. The server owns the clock: each pick has a deadline, and advance_draft makes
-- the picks that are due (CPU teams, autopilot teams, and players whose timer ran out).

-- CPU and autopilot teams pick after a short pause so the draft room can follow along.
create function public.team_on_clock(p_draft_id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pick int;
  v_league uuid;
  v_teams int;
  v_round int;
  v_index int;
begin
  select current_pick, league_id into v_pick, v_league from public.drafts where id = p_draft_id;
  select count(*) into v_teams from public.teams where league_id = v_league;
  if v_pick is null or v_teams = 0 then
    return null;
  end if;

  v_round := (v_pick - 1) / v_teams + 1;
  v_index := (v_pick - 1) % v_teams;
  return (
    select id from public.teams
    where league_id = v_league
      and draft_slot = case when v_round % 2 = 1 then v_index + 1 else v_teams - v_index end
  );
end;
$$;

-- Returns why a pick is not allowed, or null if it is.
create function public.validate_pick(p_draft_id uuid, p_team_id uuid, p_candidacy_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_league uuid;
  v_slots int;
  v_count int;
  v_party text;
  v_needed int := 0;
  r record;
begin
  select league_id into v_league from public.drafts where id = p_draft_id;

  if not exists (
    select 1 from public.candidacies c
    where c.id = p_candidacy_id
      and c.status not in ('eliminated', 'withdrawn', 'lost')
      and (c.is_public or exists (
        select 1 from public.league_candidacies lc where lc.league_id = v_league and lc.candidacy_id = c.id
      ))
  ) then
    return 'that candidacy is not available in this league';
  end if;

  if exists (select 1 from public.draft_picks where draft_id = p_draft_id and candidacy_id = p_candidacy_id) then
    return 'that candidacy has already been drafted';
  end if;

  select coalesce(sum(slot_count), 0) into v_slots from public.league_roster_slots where league_id = v_league;
  select count(*) into v_count from public.draft_picks where draft_id = p_draft_id and team_id = p_team_id;
  if v_count >= v_slots then
    return 'this roster is full';
  end if;

  select party_code into v_party from public.candidacies where id = p_candidacy_id;
  for r in
    select
      req.party_code,
      req.min_picks,
      req.max_picks,
      (
        select count(*) from public.draft_picks dp
        join public.candidacies c on c.id = dp.candidacy_id
        where dp.draft_id = p_draft_id and dp.team_id = p_team_id and c.party_code = req.party_code
      ) + case when req.party_code = v_party then 1 else 0 end as count_after
    from public.league_party_requirements req
    where req.league_id = v_league
  loop
    if r.max_picks is not null and r.count_after > r.max_picks then
      return format('this league allows at most %s %s picks', r.max_picks, r.party_code);
    end if;
    v_needed := v_needed + greatest(0, r.min_picks - r.count_after);
  end loop;

  if v_needed > v_slots - v_count - 1 then
    return 'this pick would make the party requirements impossible to meet';
  end if;

  return null;
end;
$$;

-- Autodraft: the team's own draft list first, then the default rankings. CPU strategies lean the
-- default rankings: partisan prefers its party within each tier; contrarian passes on the top two choices.
create function public.choose_auto_pick(p_draft_id uuid, p_team_id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_team public.teams;
  v_candidacy uuid;
  v_first_valid uuid;
  v_skipped int := 0;
begin
  select * into v_team from public.teams where id = p_team_id;

  if v_team.draft_list_id is not null then
    for v_candidacy in
      select candidacy_id from public.draft_list_items
      where list_id = v_team.draft_list_id and not hidden
      order by rank
    loop
      if public.validate_pick(p_draft_id, p_team_id, v_candidacy) is null then
        return v_candidacy;
      end if;
    end loop;
  end if;

  for v_candidacy in
    select cr.candidacy_id
    from public.candidacy_rankings cr
    join public.candidacies c on c.id = cr.candidacy_id
    order by
      cr.tier,
      case when v_team.cpu_strategy = 'partisan' and c.party_code = v_team.cpu_party_lean then 0 else 1 end,
      cr.default_rank
  loop
    if public.validate_pick(p_draft_id, p_team_id, v_candidacy) is null then
      v_first_valid := coalesce(v_first_valid, v_candidacy);
      if v_team.cpu_strategy = 'contrarian' and v_skipped < 2 then
        v_skipped := v_skipped + 1;
        continue;
      end if;
      return v_candidacy;
    end if;
  end loop;

  return v_first_valid;
end;
$$;

create function public.set_turn_deadline(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auto boolean;
begin
  select t.user_id is null or t.autopilot into v_auto
  from public.teams t where t.id = public.team_on_clock(p_draft_id);

  update public.drafts
  set pick_deadline = now() + case when v_auto then interval '3 seconds' else make_interval(secs => pick_seconds) end
  where id = p_draft_id;
end;
$$;

-- Ends the draft: every roster starts at the same moment, so scoring is fair.
create function public.complete_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_league uuid;
  v_now timestamptz := now();
begin
  update public.drafts
  set status = 'complete', completed_at = v_now, current_pick = null, pick_deadline = null
  where id = p_draft_id
  returning league_id into v_league;

  insert into public.roster_entries (league_id, team_id, candidacy_id, position_id, acquired_at)
  select v_league, team_id, candidacy_id, position_id, v_now
  from public.draft_picks where draft_id = p_draft_id;

  update public.leagues set status = 'active' where id = v_league;
  insert into public.league_activity (league_id, activity_type) values (v_league, 'draft_completed');
end;
$$;

create function public.record_pick(p_draft_id uuid, p_team_id uuid, p_candidacy_id uuid, p_source text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_draft public.drafts;
  v_teams int;
  v_total int;
begin
  select * into v_draft from public.drafts where id = p_draft_id;
  select count(*) into v_teams from public.teams where league_id = v_draft.league_id;
  select coalesce(sum(slot_count), 0) * v_teams into v_total
  from public.league_roster_slots where league_id = v_draft.league_id;

  insert into public.draft_picks (draft_id, team_id, candidacy_id, position_id, round, overall_pick, pick_source)
  select p_draft_id, p_team_id, p_candidacy_id, s.position_id, (v_draft.current_pick - 1) / v_teams + 1,
         v_draft.current_pick, p_source
  from public.league_roster_slots s
  where s.league_id = v_draft.league_id
  limit 1;

  if v_draft.current_pick >= v_total then
    perform public.complete_draft(p_draft_id);
  else
    update public.drafts set current_pick = current_pick + 1 where id = p_draft_id;
    perform public.set_turn_deadline(p_draft_id);
  end if;
end;
$$;

-- Makes every pick that is due. Safe to call any time, from any client or the background job.
create function public.advance_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_draft public.drafts;
  v_team public.teams;
  v_missed_pick text;
  v_candidacy uuid;
begin
  for i in 1..500 loop
    select * into v_draft from public.drafts where id = p_draft_id for update;
    exit when v_draft.status <> 'live' or v_draft.paused_remaining is not null or v_draft.pick_deadline > now();

    select * into v_team from public.teams where id = public.team_on_clock(p_draft_id);
    v_candidacy := public.choose_auto_pick(p_draft_id, v_team.id);
    if v_candidacy is null then
      -- Nothing valid is left to pick; pause so the commissioner can sort it out.
      update public.drafts set paused_remaining = interval '0' where id = p_draft_id;
      exit;
    end if;

    if v_team.user_id is not null and not v_team.autopilot then
      select missed_pick into v_missed_pick from public.leagues where id = v_draft.league_id;
      if v_missed_pick = 'autopilot' then
        update public.teams set autopilot = true where id = v_team.id;
      end if;
    end if;

    perform public.record_pick(
      p_draft_id, v_team.id, v_candidacy,
      case when v_team.user_id is null then 'cpu' else 'autodraft' end
    );
  end loop;
end;
$$;

-- Run by the background job so drafts keep moving when nobody's app is open.
create function public.advance_due_drafts()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_draft uuid;
begin
  for v_draft in
    select id from public.drafts
    where status = 'live' and paused_remaining is null and pick_deadline <= now()
  loop
    perform public.advance_draft(v_draft);
  end loop;
end;
$$;

create function public.set_draft_order(p_league_id uuid, p_team_ids uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.can_edit_league_setup(p_league_id) then
    raise exception 'only the commissioner can set the draft order before the draft';
  end if;

  update public.teams set draft_slot = null where league_id = p_league_id;
  update public.teams t set draft_slot = o.slot
  from unnest(p_team_ids) with ordinality as o (team_id, slot)
  where t.id = o.team_id and t.league_id = p_league_id;
end;
$$;

create function public.start_draft(p_league_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_league public.leagues;
  v_draft uuid;
  v_teams int;
  v_roster int;
  v_strategies text[] := array['chalk', 'contrarian', 'partisan', 'partisan'];
  v_leans text[] := array[null, null, 'D', 'R'];
begin
  select * into v_league from public.leagues where id = p_league_id for update;
  if v_league.commissioner_id is distinct from auth.uid() then
    raise exception 'only the commissioner can start the draft';
  end if;
  if v_league.status <> 'setup' then
    raise exception 'this draft has already started';
  end if;
  select id into v_draft from public.drafts where league_id = p_league_id and status = 'scheduled';
  if v_draft is null then
    raise exception 'no scheduled draft';
  end if;

  select count(*) into v_teams from public.teams where league_id = p_league_id;
  if v_league.empty_seats = 'fill_cpu' then
    for i in v_teams + 1 .. v_league.max_teams loop
      insert into public.teams (league_id, name, cpu_strategy, cpu_party_lean)
      values (p_league_id, 'CPU ' || i, v_strategies[(i - 1) % 4 + 1], v_leans[(i - 1) % 4 + 1]);
    end loop;
  else
    update public.leagues set max_teams = v_teams where id = p_league_id;
  end if;
  select count(*) into v_teams from public.teams where league_id = p_league_id;

  select coalesce(sum(slot_count), 0) into v_roster from public.league_roster_slots where league_id = p_league_id;
  if (select coalesce(sum(min_picks), 0) from public.league_party_requirements where league_id = p_league_id) > v_roster then
    raise exception 'the party requirements need more picks than the roster has';
  end if;

  -- Keep any order the commissioner set; fill the remaining slots at random.
  if exists (select 1 from public.teams where league_id = p_league_id and draft_slot > v_teams) then
    update public.teams set draft_slot = null where league_id = p_league_id;
  end if;
  update public.teams t set draft_slot = f.slot
  from (
    select id, row_number() over (order by random()) as rn
    from public.teams where league_id = p_league_id and draft_slot is null
  ) u
  join (
    select s as slot, row_number() over (order by random()) as rn
    from generate_series(1, v_teams) s
    where s not in (select draft_slot from public.teams where league_id = p_league_id and draft_slot is not null)
  ) f on f.rn = u.rn
  where t.id = u.id;

  update public.drafts set status = 'live', started_at = now(), current_pick = 1 where id = v_draft;
  perform public.set_turn_deadline(v_draft);
  update public.leagues set status = 'drafting' where id = p_league_id;
  insert into public.league_activity (league_id, actor_id, activity_type)
  values (p_league_id, auth.uid(), 'draft_started');

  perform public.advance_draft(v_draft);
end;
$$;

create function public.make_pick(p_draft_id uuid, p_candidacy_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_draft public.drafts;
  v_team uuid;
  v_error text;
begin
  select * into v_draft from public.drafts where id = p_draft_id for update;
  if v_draft.status is distinct from 'live' then
    raise exception 'this draft is not live';
  end if;
  if v_draft.paused_remaining is not null then
    raise exception 'the draft is paused';
  end if;

  v_team := public.team_on_clock(p_draft_id);
  if not exists (select 1 from public.teams where id = v_team and user_id = auth.uid()) then
    raise exception 'it is not your turn';
  end if;

  v_error := public.validate_pick(p_draft_id, v_team, p_candidacy_id);
  if v_error is not null then
    raise exception '%', v_error;
  end if;

  update public.teams set autopilot = false where id = v_team;
  perform public.record_pick(p_draft_id, v_team, p_candidacy_id, 'human');
end;
$$;

create function public.pause_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_commissioner((select league_id from public.drafts where id = p_draft_id)) then
    raise exception 'only the commissioner can pause the draft';
  end if;
  update public.drafts
  set paused_remaining = greatest(pick_deadline - now(), interval '0')
  where id = p_draft_id and status = 'live' and paused_remaining is null;
end;
$$;

create function public.resume_draft(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_commissioner((select league_id from public.drafts where id = p_draft_id)) then
    raise exception 'only the commissioner can resume the draft';
  end if;
  update public.drafts
  set pick_deadline = now() + paused_remaining, paused_remaining = null
  where id = p_draft_id and status = 'live' and paused_remaining is not null;
end;
$$;

create function public.undo_pick(p_draft_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_draft public.drafts;
  v_pick public.draft_picks;
begin
  select * into v_draft from public.drafts where id = p_draft_id for update;
  if not public.is_commissioner(v_draft.league_id) then
    raise exception 'only the commissioner can undo a pick';
  end if;
  if v_draft.status <> 'live' or v_draft.current_pick <= 1 then
    raise exception 'there is no pick to undo';
  end if;

  delete from public.draft_picks
  where draft_id = p_draft_id and overall_pick = v_draft.current_pick - 1
  returning * into v_pick;

  update public.drafts set current_pick = current_pick - 1 where id = p_draft_id;
  perform public.set_turn_deadline(p_draft_id);

  insert into public.league_activity (league_id, actor_id, activity_type, details)
  values (v_draft.league_id, auth.uid(), 'pick_undone',
          jsonb_build_object('candidacy_id', v_pick.candidacy_id, 'overall_pick', v_pick.overall_pick));
end;
$$;

-- "I'm back": turn autopilot off (or on) for your own team.
create function public.set_autopilot(p_team_id uuid, p_on boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.teams set autopilot = p_on where id = p_team_id and user_id = auth.uid();
  if not found then
    raise exception 'that is not your team';
  end if;
end;
$$;

create function public.set_team_draft_list(p_team_id uuid, p_list_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_list_id is not null and not exists (
    select 1 from public.draft_lists where id = p_list_id and owner_id = auth.uid()
  ) then
    raise exception 'that is not your draft list';
  end if;
  update public.teams set draft_list_id = p_list_id where id = p_team_id and user_id = auth.uid();
  if not found then
    raise exception 'that is not your team';
  end if;
end;
$$;

-- A practice draft against CPU teams that starts immediately and can be shared by link.
create function public.create_mock_draft(p_teams int default 6, p_roster_size int default 5, p_pick_seconds int default 60)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_league uuid;
begin
  v_league := public.create_league(
    p_name => 'Mock draft ' || to_char(now(), 'Mon DD, HH24:MI'),
    p_max_teams => p_teams,
    p_roster_size => p_roster_size,
    p_pick_seconds => p_pick_seconds
  );
  update public.leagues
  set is_mock = true, share_token = substr(replace(gen_random_uuid()::text, '-', ''), 1, 16)
  where id = v_league;
  perform public.start_draft(v_league);
  return v_league;
end;
$$;

-- What a shared mock draft link shows: each team and its picks, nothing else.
create function public.get_shared_mock(p_share_token text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'name', l.name,
    'created_at', l.created_at,
    'teams', (
      select jsonb_agg(jsonb_build_object(
        'name', t.name,
        'draft_slot', t.draft_slot,
        'picks', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'overall_pick', dp.overall_pick, 'full_name', p.full_name, 'party_code', c.party_code
          ) order by dp.overall_pick), '[]'::jsonb)
          from public.draft_picks dp
          join public.candidacies c on c.id = dp.candidacy_id
          join public.people p on p.id = c.person_id
          where dp.team_id = t.id
        )
      ) order by t.draft_slot)
      from public.teams t where t.league_id = l.id
    )
  )
  from public.leagues l
  where l.share_token = p_share_token and l.is_mock;
$$;

-- Internal helpers are not callable by clients.
revoke execute on function public.team_on_clock(uuid) from public, anon, authenticated;
revoke execute on function public.validate_pick(uuid, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.choose_auto_pick(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.set_turn_deadline(uuid) from public, anon, authenticated;
revoke execute on function public.complete_draft(uuid) from public, anon, authenticated;
revoke execute on function public.record_pick(uuid, uuid, uuid, text) from public, anon, authenticated;
revoke execute on function public.advance_due_drafts() from public, anon, authenticated;

revoke execute on function public.advance_draft(uuid) from public, anon;
revoke execute on function public.set_draft_order(uuid, uuid[]) from public, anon;
revoke execute on function public.start_draft(uuid) from public, anon;
revoke execute on function public.make_pick(uuid, uuid) from public, anon;
revoke execute on function public.pause_draft(uuid) from public, anon;
revoke execute on function public.resume_draft(uuid) from public, anon;
revoke execute on function public.undo_pick(uuid) from public, anon;
revoke execute on function public.set_autopilot(uuid, boolean) from public, anon;
revoke execute on function public.set_team_draft_list(uuid, uuid) from public, anon;
revoke execute on function public.create_mock_draft(int, int, int) from public, anon;
grant execute on function public.advance_draft(uuid) to authenticated;
grant execute on function public.set_draft_order(uuid, uuid[]) to authenticated;
grant execute on function public.start_draft(uuid) to authenticated;
grant execute on function public.make_pick(uuid, uuid) to authenticated;
grant execute on function public.pause_draft(uuid) to authenticated;
grant execute on function public.resume_draft(uuid) to authenticated;
grant execute on function public.undo_pick(uuid) to authenticated;
grant execute on function public.set_autopilot(uuid, boolean) to authenticated;
grant execute on function public.set_team_draft_list(uuid, uuid) to authenticated;
grant execute on function public.create_mock_draft(int, int, int) to authenticated;
grant execute on function public.get_shared_mock(text) to anon, authenticated;

-- Keep live drafts moving every few seconds, even with no one connected.
create extension if not exists pg_cron;
select cron.schedule('advance-due-drafts', '5 seconds', 'select public.advance_due_drafts()');
