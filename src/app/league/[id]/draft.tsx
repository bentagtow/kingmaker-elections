import { type Href, router, Stack, useLocalSearchParams } from 'expo-router';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { FlatList, ScrollView, StyleSheet, View } from 'react-native';

import { Button } from '@/components/button';
import { ChoiceGroup } from '@/components/choice-group';
import { LoadingScreen, MessageScreen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { MaxContentWidth, Spacing } from '@/constants/theme';
import { useNow } from '@/hooks/use-now';
import { useSession } from '@/hooks/use-session';
import { roundForPick, slotForPick } from '@/lib/draft';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type Draft = {
  id: string;
  status: string;
  current_pick: number | null;
  pick_deadline: string | null;
  paused_remaining: unknown;
};
type Team = {
  id: string;
  name: string;
  user_id: string | null;
  draft_slot: number | null;
  autopilot: boolean;
  draft_list_id: string | null;
};
type Pick = { overall_pick: number; team_id: string; candidacy_id: string };
type Candidacy = {
  id: string;
  party_code: string;
  fullName: string;
  otherParty: boolean;
  pollAverage: number | null;
};

type DraftView = 'available' | 'list' | 'board' | 'team';

export default function DraftRoomScreen() {
  const { id: leagueId } = useLocalSearchParams<{ id: string }>();
  const { session } = useSession();
  const now = useNow();

  const [leagueName, setLeagueName] = useState('Draft');
  const [commissionerId, setCommissionerId] = useState<string | null>(null);
  const [draft, setDraft] = useState<Draft | null | undefined>(undefined);
  const [teams, setTeams] = useState<Team[]>([]);
  const [picks, setPicks] = useState<Pick[]>([]);
  const [rosterSize, setRosterSize] = useState(0);
  // Parties this league doesn't allow at all, e.g. Republicans in a Democrats-only league.
  const [excludedParties, setExcludedParties] = useState<string[]>([]);
  const [candidacies, setCandidacies] = useState<Candidacy[]>([]);
  const [lists, setLists] = useState<{ id: string; name: string }[]>([]);
  const [view, setView] = useState<DraftView>('available');
  // The candidacies on the draft list this team chose, in the player's order.
  const [listOrder, setListOrder] = useState<string[]>([]);
  const [search, setSearch] = useState('');
  const [party, setParty] = useState('all');
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const lastNudge = useRef(0);

  const loadDraft = useCallback(async () => {
    const [draftResult, teamsResult, leagueResult, slotsResult, partyRulesResult] = await Promise.all([
      supabase
        .from('drafts')
        .select('id, status, current_pick, pick_deadline, paused_remaining')
        .eq('league_id', leagueId)
        .maybeSingle(),
      supabase.from('teams').select('id, name, user_id, draft_slot, autopilot, draft_list_id').eq('league_id', leagueId),
      supabase.from('leagues').select('name, commissioner_id').eq('id', leagueId).maybeSingle(),
      supabase.from('league_roster_slots').select('slot_count').eq('league_id', leagueId),
      supabase.from('league_party_requirements').select('party_code, max_picks').eq('league_id', leagueId),
    ]);
    setExcludedParties((partyRulesResult.data ?? []).filter((r) => r.max_picks === 0).map((r) => r.party_code));
    setDraft(draftResult.data);
    setTeams(teamsResult.data ?? []);
    if (leagueResult.data) {
      setLeagueName(leagueResult.data.name);
      setCommissionerId(leagueResult.data.commissioner_id);
    }
    setRosterSize((slotsResult.data ?? []).reduce((sum, s) => sum + s.slot_count, 0));
    if (draftResult.data) {
      const { data } = await supabase
        .from('draft_picks')
        .select('overall_pick, team_id, candidacy_id')
        .eq('draft_id', draftResult.data.id)
        .order('overall_pick');
      setPicks(data ?? []);
    }
  }, [leagueId]);

  // Candidates and polling change rarely, so they load once. The rankings view also filters out ended candidacies.
  useEffect(() => {
    Promise.all([
      supabase.from('candidacies').select('id, party_code, status, people(full_name, home_party)'),
      supabase.from('candidacy_rankings').select('candidacy_id, poll_average'),
      supabase.from('draft_lists').select('id, name').order('created_at'),
    ]).then(([candidacyResult, rankingResult, listResult]) => {
      const ranks = new Map((rankingResult.data ?? []).map((r) => [r.candidacy_id, r]));
      setCandidacies(
        (candidacyResult.data ?? [])
          .filter((c) => ranks.has(c.id))
          .map((c) => ({
            id: c.id,
            party_code: c.party_code,
            fullName: c.people?.full_name ?? '',
            otherParty: !!c.people?.home_party && c.people.home_party !== c.party_code,
            pollAverage: ranks.get(c.id)?.poll_average ?? null,
          }))
          // Sorted by facts, not the internal ranking: polling average, then name.
          .sort(
            (a, b) =>
              (b.pollAverage ?? -1) - (a.pollAverage ?? -1) ||
              a.fullName.localeCompare(b.fullName) ||
              a.party_code.localeCompare(b.party_code)
          )
      );
      setLists(listResult.data ?? []);
    });
  }, []);

  // Live updates: any change to the draft, its picks or the league's teams reloads the room.
  // The first load waits for the subscription, so no change can slip in between.
  useEffect(() => {
    const channel = supabase
      .channel(`draft-room-${leagueId}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'drafts', filter: `league_id=eq.${leagueId}` }, loadDraft)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'draft_picks' }, loadDraft)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'teams', filter: `league_id=eq.${leagueId}` }, loadDraft)
      .subscribe((status) => {
        if (status === 'SUBSCRIBED' || status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') loadDraft();
      });
    return () => {
      supabase.removeChannel(channel);
    };
  }, [leagueId, loadDraft]);

  const teamCount = teams.length;
  const isLive = draft?.status === 'live';
  const isPaused = draft?.paused_remaining != null;
  const onClock =
    isLive && draft?.current_pick
      ? teams.find((team) => team.draft_slot === slotForPick(draft.current_pick!, teamCount))
      : undefined;
  const myTeam = teams.find((team) => team.user_id === session?.user.id);
  const isMyTurn = !!onClock && onClock.id === myTeam?.id;
  const secondsLeft = draft?.pick_deadline ? Math.max(0, Math.ceil((Date.parse(draft.pick_deadline) - now) / 1000)) : 0;
  const isCommissioner = commissionerId === session?.user.id;

  // When the clock runs out, ask the server to make the due pick. The background job does the same.
  useEffect(() => {
    if (!isLive || isPaused || !draft?.pick_deadline) return;
    if (Date.parse(draft.pick_deadline) > now || now - lastNudge.current < 2500) return;
    lastNudge.current = now;
    supabase.rpc('advance_draft', { p_draft_id: draft.id }).then(() => loadDraft());
  }, [now, isLive, isPaused, draft, loadDraft]);

  const myListId = myTeam?.draft_list_id ?? null;
  useEffect(() => {
    if (!myListId) return;
    supabase
      .from('draft_list_items')
      .select('candidacy_id')
      .eq('list_id', myListId)
      .eq('hidden', false)
      .order('rank')
      .then(({ data }) => setListOrder((data ?? []).map((item) => item.candidacy_id)));
  }, [myListId]);

  const pickedIds = useMemo(() => new Set(picks.map((p) => p.candidacy_id)), [picks]);
  const candidacyById = useMemo(() => new Map(candidacies.map((c) => [c.id, c])), [candidacies]);
  const available = useMemo(() => {
    const query = search.trim().toLowerCase();
    return candidacies.filter(
      (c) =>
        !pickedIds.has(c.id) &&
        !excludedParties.includes(c.party_code) &&
        (party === 'all' || c.party_code === party) &&
        (!query || c.fullName.toLowerCase().includes(query))
    );
  }, [candidacies, pickedIds, excludedParties, party, search]);
  const myListAvailable = useMemo(
    () =>
      myListId
        ? listOrder
            .map((id) => candidacyById.get(id))
            .filter((c): c is Candidacy => !!c && !pickedIds.has(c.id) && !excludedParties.includes(c.party_code))
        : [],
    [myListId, listOrder, candidacyById, pickedIds, excludedParties]
  );

  async function run(action: string, call: () => PromiseLike<{ error: unknown }>) {
    setBusy(action);
    setError(null);
    const { error } = await call();
    setBusy(null);
    if (error) setError(errorMessage(error));
    await loadDraft();
  }

  if (draft === undefined) return <LoadingScreen />;
  if (draft === null) return <MessageScreen message="This draft doesn't exist, or you're not in this league." />;

  const label = (candidacyId: string) => {
    const c = candidacyById.get(candidacyId);
    return c ? `${c.fullName} (${c.party_code})` : '…';
  };
  const orderedTeams = [...teams].sort((a, b) => (a.draft_slot ?? 99) - (b.draft_slot ?? 99));
  const myPicks = picks.filter((p) => p.team_id === myTeam?.id);

  // A candidate with a Draft button on your turn. `position` is shown only for your own list.
  const candidateRow = (item: Candidacy, position?: number) => (
    <ThemedView type="backgroundElement" style={styles.candidate}>
      {position != null && (
        <ThemedText type="small" themeColor="textSecondary" style={styles.rank}>
          {position}
        </ThemedText>
      )}
      <View style={styles.flex}>
        <ThemedText>
          {item.fullName} ({item.party_code})
        </ThemedText>
        <ThemedText type="small" themeColor="textSecondary">
          {item.pollAverage != null ? `${item.pollAverage}% in primary polls` : item.otherParty ? 'Other party' : ' '}
        </ThemedText>
      </View>
      {isMyTurn && !isPaused && (
        <Button
          label="Draft"
          busy={busy === item.id}
          onPress={() => run(item.id, () => supabase.rpc('make_pick', { p_draft_id: draft.id, p_candidacy_id: item.id }))}
        />
      )}
    </ThemedView>
  );

  return (
    <ThemedView style={styles.container}>
      <Stack.Screen options={{ title: leagueName }} />
      <View style={styles.inner}>
        <ThemedView type="backgroundElement" style={styles.status}>
          {draft.status === 'scheduled' && (
            <>
              <ThemedText type="subtitle">Waiting to start</ThemedText>
              <ThemedText themeColor="textSecondary">The commissioner starts the draft from the league page.</ThemedText>
              {isCommissioner && (
                <Button
                  label="Start the draft"
                  busy={busy === 'start'}
                  onPress={() => run('start', () => supabase.rpc('start_draft', { p_league_id: leagueId }))}
                />
              )}
            </>
          )}
          {isLive && onClock && draft.current_pick && (
            <>
              <ThemedText type="small" themeColor="textSecondary">
                Round {roundForPick(draft.current_pick, teamCount)} · Pick {draft.current_pick} of {teamCount * rosterSize}
              </ThemedText>
              <ThemedText type="subtitle">{isMyTurn ? 'Your pick!' : `${onClock.name} is picking`}</ThemedText>
              <ThemedText themeColor="textSecondary">{isPaused ? 'Paused' : `${secondsLeft}s left`}</ThemedText>
            </>
          )}
          {draft.status === 'complete' && (
            <>
              <ThemedText type="subtitle">The draft is complete</ThemedText>
              <Button label="See the league" onPress={() => router.replace(`/league/${leagueId}` as Href)} />
            </>
          )}
          {myTeam?.autopilot && isLive && (
            <View style={styles.row}>
              <ThemedText style={styles.flex}>You&apos;re on autopilot.</ThemedText>
              <Button
                label="I'm back"
                onPress={() => run('back', () => supabase.rpc('set_autopilot', { p_team_id: myTeam.id, p_on: false }))}
              />
            </View>
          )}
          {isCommissioner && isLive && (
            <View style={styles.row}>
              <Button
                label={isPaused ? 'Resume' : 'Pause'}
                variant="secondary"
                busy={busy === 'pause'}
                onPress={() =>
                  run('pause', () =>
                    supabase.rpc(isPaused ? 'resume_draft' : 'pause_draft', { p_draft_id: draft.id })
                  )
                }
              />
              <Button
                label="Undo last pick"
                variant="secondary"
                busy={busy === 'undo'}
                disabled={picks.length === 0}
                onPress={() => run('undo', () => supabase.rpc('undo_pick', { p_draft_id: draft.id }))}
              />
            </View>
          )}
          {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
        </ThemedView>

        <ChoiceGroup
          value={view}
          onChange={setView}
          choices={[
            { label: 'Available', value: 'available' },
            { label: 'My list', value: 'list' },
            { label: 'Board', value: 'board' },
            { label: 'My team', value: 'team' },
          ]}
        />

        {view === 'available' && (
          <FlatList
            style={styles.flex}
            data={available}
            keyExtractor={(c) => c.id}
            keyboardShouldPersistTaps="handled"
            contentContainerStyle={styles.list}
            ListHeaderComponent={
              <View style={styles.filters}>
                <TextField placeholder="Search candidates" value={search} onChangeText={setSearch} autoCorrect={false} />
                {excludedParties.length === 0 && (
                  <ChoiceGroup
                    value={party}
                    onChange={setParty}
                    choices={[
                      { label: 'All', value: 'all' },
                      { label: 'Democrats', value: 'D' },
                      { label: 'Republicans', value: 'R' },
                    ]}
                  />
                )}
              </View>
            }
            renderItem={({ item }) => candidateRow(item)}
          />
        )}

        {view === 'list' && (
          <FlatList
            style={styles.flex}
            data={myListAvailable}
            keyExtractor={(c) => c.id}
            contentContainerStyle={styles.list}
            ListEmptyComponent={
              <ThemedText themeColor="textSecondary">
                {myTeam?.draft_list_id
                  ? 'Everyone on your list has been drafted.'
                  : 'Choose one of your draft lists in My team to see it here, in your order. Make lists from the home screen.'}
              </ThemedText>
            }
            renderItem={({ item, index }) => candidateRow(item, index + 1)}
          />
        )}

        {view === 'board' && (
          <ScrollView horizontal style={styles.flex}>
            <View style={styles.board}>
              {orderedTeams.map((team) => (
                <View key={team.id} style={styles.boardColumn}>
                  <ThemedText type="smallBold" numberOfLines={1}>
                    {team.name}
                  </ThemedText>
                  {Array.from({ length: rosterSize }, (_, round) => {
                    const pick = picks.find(
                      (p) => p.team_id === team.id && roundForPick(p.overall_pick, teamCount) === round + 1
                    );
                    return (
                      <ThemedView key={round} type={pick ? 'backgroundSelected' : 'backgroundElement'} style={styles.boardCell}>
                        <ThemedText type="small" numberOfLines={2}>
                          {pick ? label(pick.candidacy_id) : ' '}
                        </ThemedText>
                      </ThemedView>
                    );
                  })}
                </View>
              ))}
            </View>
          </ScrollView>
        )}

        {view === 'team' && (
          <ScrollView style={styles.flex} contentContainerStyle={styles.list}>
            {myTeam ? (
              <>
                <ThemedText type="smallBold">
                  {myPicks.length} of {rosterSize} picks
                </ThemedText>
                {myPicks.map((p) => (
                  <ThemedView key={p.overall_pick} type="backgroundElement" style={styles.candidate}>
                    <ThemedText>{label(p.candidacy_id)}</ThemedText>
                  </ThemedView>
                ))}
                <ChoiceGroup
                  label="Autodraft uses"
                  value={myTeam.draft_list_id ?? 'default'}
                  onChange={(value) =>
                    run('list', () =>
                      supabase.rpc('set_team_draft_list', {
                        p_team_id: myTeam.id,
                        p_list_id: value === 'default' ? (null as unknown as string) : value,
                      })
                    )
                  }
                  choices={[{ label: 'Default rankings', value: 'default' }, ...lists.map((l) => ({ label: l.name, value: l.id }))]}
                />
              </>
            ) : (
              <ThemedText themeColor="textSecondary">You&apos;re watching this draft.</ThemedText>
            )}
          </ScrollView>
        )}
      </View>
    </ThemedView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    alignItems: 'center',
  },
  inner: {
    flex: 1,
    width: '100%',
    maxWidth: MaxContentWidth,
    padding: Spacing.three,
    gap: Spacing.three,
  },
  status: {
    padding: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.two,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: Spacing.two,
  },
  flex: {
    flex: 1,
  },
  filters: {
    gap: Spacing.two,
    marginBottom: Spacing.two,
  },
  list: {
    gap: Spacing.two,
    paddingBottom: Spacing.six,
  },
  candidate: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.three,
  },
  rank: {
    width: Spacing.five,
  },
  board: {
    flexDirection: 'row',
    gap: Spacing.two,
  },
  boardColumn: {
    width: 140,
    gap: Spacing.two,
  },
  boardCell: {
    minHeight: 56,
    padding: Spacing.two,
    borderRadius: Spacing.two,
  },
});
