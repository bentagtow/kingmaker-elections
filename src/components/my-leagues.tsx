import { type Href, Link, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';

import { Button } from '@/components/button';
import { Card } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';
import { useSession } from '@/hooks/use-session';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type MyLeague = {
  teamName: string;
  id: string;
  name: string;
  status: string;
  isMock: boolean;
};

const STATUS_LABELS: Record<string, string> = {
  setup: 'Waiting to draft',
  drafting: 'Drafting now',
  active: 'In season',
  complete: 'Finished',
};

function LeagueRow({ league }: { league: MyLeague }) {
  const href = (league.status === 'drafting' ? `/league/${league.id}/draft` : `/league/${league.id}`) as Href;

  return (
    <Link href={href} asChild>
      <Pressable style={({ pressed }) => pressed && styles.pressed}>
        <ThemedView type="backgroundSelected" style={styles.row}>
          <View style={styles.rowText}>
            <ThemedText>{league.name}</ThemedText>
            <ThemedText type="small" themeColor="textSecondary">
              {league.teamName}
            </ThemedText>
          </View>
          <ThemedText type="small" themeColor="textSecondary">
            {STATUS_LABELS[league.status] ?? league.status}
          </ThemedText>
        </ThemedView>
      </Pressable>
    </Link>
  );
}

export function MyLeagues() {
  const { session } = useSession();
  const [leagues, setLeagues] = useState<MyLeague[] | null>(null);
  const [startingMock, setStartingMock] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useFocusEffect(
    useCallback(() => {
      if (!session) return;
      supabase
        .from('teams')
        .select('name, leagues(id, name, status, is_mock, created_at)')
        .eq('user_id', session.user.id)
        .then(({ data, error }) => {
          if (error) {
            setError(error.message);
            return;
          }
          setLeagues(
            (data ?? [])
              .filter((team) => team.leagues)
              .sort((a, b) => (b.leagues!.created_at > a.leagues!.created_at ? 1 : -1))
              .map((team) => ({
                teamName: team.name,
                id: team.leagues!.id,
                name: team.leagues!.name,
                status: team.leagues!.status,
                isMock: team.leagues!.is_mock,
              }))
          );
        });
    }, [session])
  );

  async function startMockDraft() {
    setStartingMock(true);
    setError(null);
    const { data, error } = await supabase.rpc('create_mock_draft');
    setStartingMock(false);
    if (error) setError(errorMessage(error));
    else router.push(`/league/${data}/draft` as Href);
  }

  const realLeagues = leagues?.filter((league) => !league.isMock) ?? [];
  const mockDrafts = leagues?.filter((league) => league.isMock).slice(0, 5) ?? [];

  return (
    <>
      <Card>
        <ThemedText type="subtitle">Your leagues</ThemedText>
        {leagues && realLeagues.length === 0 && (
          <ThemedText themeColor="textSecondary">You&apos;re not in any leagues yet.</ThemedText>
        )}
        {realLeagues.map((league) => (
          <LeagueRow key={league.id} league={league} />
        ))}
        <View style={styles.actions}>
          <Button label="Create a league" onPress={() => router.push('/league/new' as Href)} />
          <Button label="Join with a code" variant="secondary" onPress={() => router.push('/join' as Href)} />
        </View>
      </Card>

      <Card>
        <ThemedText type="subtitle">Practice</ThemedText>
        <ThemedText themeColor="textSecondary">Draft against computer teams. Nothing counts.</ThemedText>
        <Button label="Start a mock draft" busy={startingMock} onPress={startMockDraft} />
        <Button label="My draft lists" variant="secondary" onPress={() => router.push('/lists' as Href)} />
        {mockDrafts.length > 0 && (
          <ThemedText type="smallBold" style={styles.subheading}>
            Recent mock drafts
          </ThemedText>
        )}
        {mockDrafts.map((league) => (
          <LeagueRow key={league.id} league={league} />
        ))}
      </Card>

      {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
    </>
  );
}

const styles = StyleSheet.create({
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.two,
  },
  rowText: {
    flex: 1,
    gap: Spacing.half,
  },
  actions: {
    gap: Spacing.two,
    marginTop: Spacing.two,
  },
  subheading: {
    marginTop: Spacing.two,
  },
  pressed: {
    opacity: 0.7,
  },
});
