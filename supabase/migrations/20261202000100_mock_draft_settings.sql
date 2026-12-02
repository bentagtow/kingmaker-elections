-- Mock drafts take the same practice-relevant settings as leagues, plus the player's draft position.

drop function public.create_mock_draft(int, int, int);

create function public.create_mock_draft(
  p_teams int default 6,
  p_roster_size int default 5,
  p_pick_seconds int default 60,
  p_preset text default 'open',
  -- Null means a random position.
  p_draft_slot int default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_league uuid;
begin
  if p_draft_slot is not null and p_draft_slot not between 1 and p_teams then
    raise exception 'draft position must be between 1 and %', p_teams;
  end if;

  v_league := public.create_league(
    p_name => 'Mock draft ' || to_char(now(), 'Mon DD, HH24:MI'),
    p_max_teams => p_teams,
    p_roster_size => p_roster_size,
    p_preset => p_preset,
    p_pick_seconds => p_pick_seconds
  );
  update public.leagues
  set is_mock = true, share_token = substr(replace(gen_random_uuid()::text, '-', ''), 1, 16)
  where id = v_league;

  -- start_draft keeps a slot that is already set and fills the CPU seats around it.
  if p_draft_slot is not null then
    update public.teams set draft_slot = p_draft_slot where league_id = v_league and user_id = auth.uid();
  end if;

  perform public.start_draft(v_league);
  return v_league;
end;
$$;

revoke execute on function public.create_mock_draft(int, int, int, text, int) from public, anon;
grant execute on function public.create_mock_draft(int, int, int, text, int) to authenticated;
