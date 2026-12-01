-- League and draft settings, draft state, personal draft lists and join requests.

-- One-person leagues are allowed, for trying the game out.
alter table public.leagues drop constraint leagues_max_teams_check;
alter table public.leagues add constraint leagues_max_teams_check check (max_teams between 1 and 8);

alter table public.leagues
  add column approve_joins boolean not null default false,
  add column is_mock boolean not null default false,
  add column share_token text unique,
  -- What happens when a player's pick timer runs out.
  add column missed_pick text not null default 'autopick' check (missed_pick in ('autopick', 'autopilot')),
  -- What happens to empty seats when the draft starts.
  add column empty_seats text not null default 'fill_cpu' check (empty_seats in ('fill_cpu', 'shrink'));

alter table public.league_roster_slots
  add constraint league_roster_slots_max_check check (slot_count <= 10);

alter table public.drafts alter column pick_seconds set default 60;
alter table public.drafts drop constraint drafts_pick_seconds_check;
alter table public.drafts add constraint drafts_pick_seconds_check check (pick_seconds between 15 and 600);

alter table public.drafts
  add column current_pick int,
  add column pick_deadline timestamptz,
  -- Set while the draft is paused: the time left on the clock.
  add column paused_remaining interval;

create table public.draft_lists (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles (id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now()
);

create index draft_lists_owner_id_idx on public.draft_lists (owner_id);

create table public.draft_list_items (
  list_id uuid not null references public.draft_lists (id) on delete cascade,
  candidacy_id uuid not null references public.candidacies (id) on delete cascade,
  rank int not null,
  starred boolean not null default false,
  hidden boolean not null default false,
  primary key (list_id, candidacy_id)
);

alter table public.teams
  add column autopilot boolean not null default false,
  -- The list autodraft uses for this team.
  add column draft_list_id uuid references public.draft_lists (id) on delete set null;

create table public.league_join_requests (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'approved', 'denied')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references public.profiles (id) on delete set null
);

create unique index league_join_requests_pending_idx
  on public.league_join_requests (league_id, user_id)
  where status = 'pending';

alter table public.league_activity drop constraint league_activity_activity_type_check;
alter table public.league_activity add constraint league_activity_activity_type_check check (
  activity_type in (
    'rule_changed', 'score_adjusted', 'event_overridden', 'override_lapsed',
    'member_joined', 'member_left', 'invite_reset', 'draft_started', 'pick_undone', 'draft_completed'
  )
);

-- Access: draft lists belong to their owner; join requests are visible to the requester and the commissioner.
alter table public.draft_lists enable row level security;
alter table public.draft_list_items enable row level security;
alter table public.league_join_requests enable row level security;

grant select, insert, update, delete on public.draft_lists, public.draft_list_items to authenticated;
grant select on public.league_join_requests to authenticated;

create policy draft_lists_owner on public.draft_lists for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid());

create policy draft_list_items_owner on public.draft_list_items for all to authenticated
  using (exists (select 1 from public.draft_lists l where l.id = list_id and l.owner_id = auth.uid()))
  with check (exists (select 1 from public.draft_lists l where l.id = list_id and l.owner_id = auth.uid()));

create policy league_join_requests_read on public.league_join_requests for select to authenticated
  using (user_id = auth.uid() or public.is_admin() or public.is_commissioner(league_id));

-- Live draft rooms listen for these changes.
alter publication supabase_realtime add table public.drafts, public.draft_picks, public.teams;
