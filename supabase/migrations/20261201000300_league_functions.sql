-- Creating, joining and leaving leagues. Every write goes through these functions, which check who is calling.

create function public.create_league(
  p_name text,
  p_max_teams int,
  p_roster_size int,
  p_preset text default 'open',
  p_season_phase text default 'full_cycle',
  p_pick_seconds int default 60,
  p_missed_pick text default 'autopick',
  p_empty_seats text default 'fill_cpu',
  p_approve_joins boolean default false,
  p_team_name text default null,
  p_scheduled_at timestamptz default null,
  p_scoring_preset text default 'Standard'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_league uuid;
  v_season uuid;
begin
  if v_uid is null then
    raise exception 'sign in to create a league';
  end if;
  if p_roster_size not between 2 and 10 then
    raise exception 'roster size must be between 2 and 10';
  end if;
  if p_preset not in ('open', 'democrats', 'republicans') then
    raise exception 'unknown preset %', p_preset;
  end if;

  select s.id into v_season
  from public.seasons s
  join public.races r on r.id = s.race_id
  where r.name = '2028 President' and s.phase = p_season_phase;
  if v_season is null then
    raise exception 'unknown season %', p_season_phase;
  end if;

  insert into public.leagues (name, commissioner_id, season_id, max_teams, approve_joins, missed_pick, empty_seats)
  values (p_name, v_uid, v_season, p_max_teams, p_approve_joins, p_missed_pick, p_empty_seats)
  returning id into v_league;

  insert into public.teams (league_id, user_id, name)
  select v_league, v_uid, coalesce(p_team_name, display_name || '''s team')
  from public.profiles where id = v_uid;

  insert into public.drafts (league_id, pick_seconds, scheduled_at)
  values (v_league, p_pick_seconds, p_scheduled_at);

  insert into public.league_roster_slots (league_id, position_id, slot_count)
  select v_league, id, p_roster_size from public.positions where code = 'PRES';

  if p_preset = 'democrats' then
    insert into public.league_party_requirements (league_id, party_code, min_picks, max_picks)
    values (v_league, 'R', 0, 0);
  elsif p_preset = 'republicans' then
    insert into public.league_party_requirements (league_id, party_code, min_picks, max_picks)
    values (v_league, 'D', 0, 0);
  end if;

  insert into public.scoring_rules (league_id, event_type, rule_kind, points, unit_size, placement)
  select v_league, r.event_type, r.rule_kind, r.points, r.unit_size, r.placement
  from public.scoring_rules r
  join public.scoring_presets p on p.id = r.preset_id
  where p.name = p_scoring_preset;

  return v_league;
end;
$$;

create function public.join_league(p_invite_code text, p_team_name text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_league public.leagues;
begin
  if v_uid is null then
    raise exception 'sign in to join a league';
  end if;

  select * into v_league from public.leagues where invite_code = p_invite_code and not is_mock;
  if not found then
    raise exception 'invalid invite code';
  end if;
  if exists (select 1 from public.teams where league_id = v_league.id and user_id = v_uid) then
    return 'already_member';
  end if;
  if v_league.status <> 'setup' then
    raise exception 'this league has already drafted';
  end if;

  if v_league.approve_joins then
    insert into public.league_join_requests (league_id, user_id)
    values (v_league.id, v_uid)
    on conflict do nothing;
    return 'requested';
  end if;

  if (select count(*) from public.teams where league_id = v_league.id) >= v_league.max_teams then
    raise exception 'this league is full';
  end if;

  insert into public.teams (league_id, user_id, name)
  select v_league.id, v_uid, coalesce(p_team_name, display_name || '''s team')
  from public.profiles where id = v_uid;

  insert into public.league_activity (league_id, actor_id, activity_type)
  values (v_league.id, v_uid, 'member_joined');

  return 'joined';
end;
$$;

create function public.review_join_request(p_request_id uuid, p_approve boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request public.league_join_requests;
  v_league public.leagues;
begin
  select * into v_request from public.league_join_requests where id = p_request_id and status = 'pending';
  if not found then
    raise exception 'no pending request';
  end if;
  select * into v_league from public.leagues where id = v_request.league_id;
  if v_league.commissioner_id <> auth.uid() then
    raise exception 'only the commissioner can review join requests';
  end if;

  if p_approve then
    if v_league.status <> 'setup' then
      raise exception 'this league has already drafted';
    end if;
    if (select count(*) from public.teams where league_id = v_league.id) >= v_league.max_teams then
      raise exception 'this league is full';
    end if;
    insert into public.teams (league_id, user_id, name)
    select v_league.id, v_request.user_id, display_name || '''s team'
    from public.profiles where id = v_request.user_id;
    insert into public.league_activity (league_id, actor_id, activity_type)
    values (v_league.id, v_request.user_id, 'member_joined');
  end if;

  update public.league_join_requests
  set status = case when p_approve then 'approved' else 'denied' end, decided_at = now(), decided_by = auth.uid()
  where id = p_request_id;
end;
$$;

create function public.reset_invite_code(p_league_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
begin
  if not public.is_commissioner(p_league_id) then
    raise exception 'only the commissioner can reset the invite link';
  end if;

  update public.leagues set invite_code = v_code where id = p_league_id;
  insert into public.league_activity (league_id, actor_id, activity_type)
  values (p_league_id, auth.uid(), 'invite_reset');
  return v_code;
end;
$$;

-- Before the draft the seat opens up; after it, the team becomes a CPU team so standings stay intact.
-- A leaving commissioner hands the role to the longest-standing human member.
create function public.leave_league(p_league_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_league public.leagues;
  v_team uuid;
  v_successor uuid;
begin
  select * into v_league from public.leagues where id = p_league_id;
  select id into v_team from public.teams where league_id = p_league_id and user_id = v_uid;
  if v_team is null then
    raise exception 'you are not in this league';
  end if;

  if v_league.status = 'setup' then
    delete from public.teams where id = v_team;
  else
    update public.teams set user_id = null, cpu_strategy = 'chalk', autopilot = false where id = v_team;
  end if;

  insert into public.league_activity (league_id, actor_id, activity_type)
  values (p_league_id, v_uid, 'member_left');

  if v_league.commissioner_id = v_uid then
    select user_id into v_successor
    from public.teams
    where league_id = p_league_id and user_id is not null
    order by created_at
    limit 1;

    if v_successor is not null then
      update public.leagues set commissioner_id = v_successor where id = p_league_id;
    elsif v_league.status = 'setup' then
      delete from public.leagues where id = p_league_id;
    end if;
  end if;
end;
$$;

revoke execute on function public.create_league(text, int, int, text, text, int, text, text, boolean, text, timestamptz, text) from public, anon;
revoke execute on function public.join_league(text, text) from public, anon;
revoke execute on function public.review_join_request(uuid, boolean) from public, anon;
revoke execute on function public.reset_invite_code(uuid) from public, anon;
revoke execute on function public.leave_league(uuid) from public, anon;
grant execute on function public.create_league(text, int, int, text, text, int, text, text, boolean, text, timestamptz, text) to authenticated;
grant execute on function public.join_league(text, text) to authenticated;
grant execute on function public.review_join_request(uuid, boolean) to authenticated;
grant execute on function public.reset_invite_code(uuid) to authenticated;
grant execute on function public.leave_league(uuid) to authenticated;
