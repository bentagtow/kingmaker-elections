import * as Linking from 'expo-linking';
import { type Href, router, Stack, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Platform, Share, StyleSheet, View } from 'react-native';

import { Button } from '@/components/button';
import { Card, LoadingScreen, MessageScreen, Screen } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';
import { useSession } from '@/hooks/use-session';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type League = {
  id: string;
  name: string;
  status: string;
  commissioner_id: string;
  invite_code: string;
  max_teams: number;
  is_mock: boolean;
  share_token: string | null;
};

type Team = {
  id: string;
  name: string;
  user_id: string | null;
  cpu_strategy: string | null;
  roster: string[];
  points: number;
};

type Activity = { id: string; activity_type: string; created_at: string };

const ACTIVITY_LABELS: Record<string, string> = {
  member_joined: 'A player joined',
  member_left: 'A player left',
  invite_reset: 'The invite link was reset',
  draft_started: 'The draft started',
  pick_undone: 'The commissioner undid a pick',
  draft_completed: 'The draft finished',
  rule_changed: 'A scoring rule changed (the season was rescored)',
  score_adjusted: 'The commissioner adjusted a team’s points',
  event_overridden: 'The commissioner overrode a result',
  override_lapsed: 'An override stopped applying after a correction',
};

function shareUrl(path: string) {
  return Platform.OS === 'web' ? `${window.location.origin}${path}` : Linking.createURL(path);
}

export default function LeagueScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { session } = useSession();
  const [league, setLeague] = useState<League | null | undefined>(undefined);
  const [teams, setTeams] = useState<Team[]>([]);
  const [activity, setActivity] = useState<Activity[]>([]);
  const [requests, setRequests] = useState<{ id: string }[]>([]);
  const [busy, setBusy] = useState<string | null>(null);
  const [confirmLeave, setConfirmLeave] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [leagueResult, teamsResult, scoresResult, activityResult, requestsResult] = await Promise.all([
      supabase
        .from('leagues')
        .select('id, name, status, commissioner_id, invite_code, max_teams, is_mock, share_token')
        .eq('id', id)
        .maybeSingle(),
      supabase
        .from('teams')
        .select('id, name, user_id, cpu_strategy, roster_entries(candidacies(party_code, people(full_name)))')
        .eq('league_id', id)
        .order('created_at'),
      supabase.from('team_scores').select('team_id, total_points').eq('league_id', id),
      supabase
        .from('league_activity')
        .select('id, activity_type, created_at')
        .eq('league_id', id)
        .order('created_at', { ascending: false })
        .limit(15),
      supabase.from('league_join_requests').select('id').eq('league_id', id).eq('status', 'pending'),
    ]);

    const points = new Map((scoresResult.data ?? []).map((s) => [s.team_id, Number(s.total_points ?? 0)]));
    setLeague(leagueResult.data);
    setTeams(
      (teamsResult.data ?? [])
        .map((team) => ({
          id: team.id,
          name: team.name,
          user_id: team.user_id,
          cpu_strategy: team.cpu_strategy,
          roster: team.roster_entries.map(
            (entry) => `${entry.candidacies?.people?.full_name} (${entry.candidacies?.party_code})`
          ),
          points: points.get(team.id) ?? 0,
        }))
        .sort((a, b) => b.points - a.points)
    );
    setActivity(activityResult.data ?? []);
    setRequests(requestsResult.data ?? []);
  }, [id]);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load])
  );

  async function run(action: string, call: () => PromiseLike<{ error: unknown }>) {
    setBusy(action);
    setError(null);
    const { error } = await call();
    setBusy(null);
    if (error) setError(errorMessage(error));
    await load();
    return !error;
  }

  if (league === undefined) return <LoadingScreen />;
  if (league === null) return <MessageScreen message="This league doesn't exist, or you're not in it." />;

  const isCommissioner = league.commissioner_id === session?.user.id;
  const inviteLink = shareUrl(`/join/${league.invite_code}`);
  const mockLink = league.share_token ? shareUrl(`/mock/${league.share_token}`) : null;

  return (
    <Screen>
      <Stack.Screen options={{ title: league.name }} />

      {(league.status === 'drafting' || (league.status === 'setup' && isCommissioner)) && (
        <Card>
          <ThemedText type="subtitle">{league.status === 'drafting' ? 'The draft is live' : 'Ready to draft?'}</ThemedText>
          {league.status === 'setup' && (
            <ThemedText themeColor="textSecondary">
              {teams.length} of {league.max_teams} seats taken. Starting the draft locks the league settings.
            </ThemedText>
          )}
          {league.status === 'setup' ? (
            <Button
              label="Start the draft"
              busy={busy === 'start'}
              onPress={async () => {
                if (await run('start', () => supabase.rpc('start_draft', { p_league_id: league.id }))) {
                  router.push(`/league/${league.id}/draft` as Href);
                }
              }}
            />
          ) : (
            <Button label="Go to the draft room" onPress={() => router.push(`/league/${league.id}/draft` as Href)} />
          )}
        </Card>
      )}

      {league.status === 'setup' && !league.is_mock && (
        <Card>
          <ThemedText type="subtitle">Invite friends</ThemedText>
          <ThemedText type="small" themeColor="textSecondary" selectable>
            {inviteLink}
          </ThemedText>
          <ThemedText type="small" themeColor="textSecondary">
            Invite code: {league.invite_code}
          </ThemedText>
          <Button label="Share invite link" onPress={() => Share.share({ message: `Join my Kingmaker league: ${inviteLink}` })} />
          {isCommissioner && (
            <Button
              label="Reset invite link"
              variant="secondary"
              busy={busy === 'reset'}
              onPress={() => run('reset', () => supabase.rpc('reset_invite_code', { p_league_id: league.id }))}
            />
          )}
        </Card>
      )}

      {isCommissioner && requests.length > 0 && (
        <Card>
          <ThemedText type="subtitle">Join requests</ThemedText>
          {requests.map((request) => (
            <View key={request.id} style={styles.requestRow}>
              <ThemedText style={styles.flex}>A player wants to join</ThemedText>
              <Button
                label="Approve"
                onPress={() => run('review', () => supabase.rpc('review_join_request', { p_request_id: request.id, p_approve: true }))}
              />
              <Button
                label="Deny"
                variant="secondary"
                onPress={() => run('review', () => supabase.rpc('review_join_request', { p_request_id: request.id, p_approve: false }))}
              />
            </View>
          ))}
        </Card>
      )}

      {league.is_mock && mockLink && (
        <Card>
          <ThemedText type="subtitle">Share this mock draft</ThemedText>
          <ThemedText type="small" themeColor="textSecondary" selectable>
            {mockLink}
          </ThemedText>
          <Button label="Share link" onPress={() => Share.share({ message: `My Kingmaker mock draft: ${mockLink}` })} />
        </Card>
      )}

      <Card>
        <ThemedText type="subtitle">{league.status === 'setup' ? 'Teams' : 'Standings'}</ThemedText>
        {teams.map((team, index) => (
          <ThemedView key={team.id} type="backgroundSelected" style={styles.team}>
            <View style={styles.teamHeader}>
              <ThemedText style={styles.flex}>
                {league.status === 'setup' ? '' : `${index + 1}. `}
                {team.name}
                {team.user_id === session?.user.id ? ' (you)' : team.cpu_strategy ? ' (computer)' : ''}
              </ThemedText>
              {league.status !== 'setup' && <ThemedText type="smallBold">{team.points} pts</ThemedText>}
            </View>
            {team.roster.length > 0 && (
              <ThemedText type="small" themeColor="textSecondary">
                {team.roster.join(' · ')}
              </ThemedText>
            )}
          </ThemedView>
        ))}
      </Card>

      {activity.length > 0 && (
        <Card>
          <ThemedText type="subtitle">Activity</ThemedText>
          {activity.map((item) => (
            <View key={item.id} style={styles.activityRow}>
              <ThemedText type="small" style={styles.flex}>
                {ACTIVITY_LABELS[item.activity_type] ?? item.activity_type}
              </ThemedText>
              <ThemedText type="small" themeColor="textSecondary">
                {new Date(item.created_at).toLocaleDateString()}
              </ThemedText>
            </View>
          ))}
        </Card>
      )}

      {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}

      {!league.is_mock && (
        <Button
          label={confirmLeave ? 'Tap again to leave this league' : 'Leave league'}
          variant="secondary"
          busy={busy === 'leave'}
          onPress={async () => {
            if (!confirmLeave) {
              setConfirmLeave(true);
              return;
            }
            if (await run('leave', () => supabase.rpc('leave_league', { p_league_id: league.id }))) {
              router.replace('/');
            }
          }}
        />
      )}
    </Screen>
  );
}

const styles = StyleSheet.create({
  team: {
    padding: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.one,
  },
  teamHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: Spacing.two,
  },
  requestRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: Spacing.two,
  },
  activityRow: {
    flexDirection: 'row',
    gap: Spacing.two,
  },
  flex: {
    flex: 1,
  },
});
