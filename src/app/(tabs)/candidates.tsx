import { useEffect, useMemo, useState } from 'react';
import { ActivityIndicator, StyleSheet, View } from 'react-native';

import { Card, Screen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';
import { supabase } from '@/lib/supabase';

type Person = {
  id: string;
  fullName: string;
  homeParty: string | null;
  candidacies: { id: string; party: string; status: string; pollAverage: number | null }[];
};

const PARTY_NAMES: Record<string, string> = { D: 'Democratic', R: 'Republican' };
const LEADERS_PER_PARTY = 3;

const normalize = (text: string) =>
  text
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase();

// One factual line per person: their best polling number, or whether they've declared.
function factLine(person: Person) {
  const polled = person.candidacies
    .filter((c) => c.pollAverage != null)
    .sort((a, b) => b.pollAverage! - a.pollAverage!)[0];
  if (polled) return `${polled.pollAverage}% in ${PARTY_NAMES[polled.party] ?? polled.party} primary polls`;
  const declared = person.candidacies.find((c) => c.status !== 'speculative');
  return declared ? `Declared as a ${PARTY_NAMES[declared.party] ?? declared.party}` : "Hasn't declared yet";
}

function PersonCard({ person }: { person: Person }) {
  return (
    <ThemedView type="backgroundElement" style={styles.card}>
      <View style={styles.cardText}>
        <ThemedText>{person.fullName}</ThemedText>
        <ThemedText type="small" themeColor="textSecondary">
          {factLine(person)}
        </ThemedText>
      </View>
      <View style={styles.parties}>
        {person.candidacies
          .map((c) => c.party)
          .sort()
          .map((party) => (
            <ThemedView key={party} type="backgroundSelected" style={styles.party}>
              <ThemedText type="smallBold">{party}</ThemedText>
            </ThemedView>
          ))}
      </View>
    </ThemedView>
  );
}

export default function CandidatesScreen() {
  const [people, setPeople] = useState<Person[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [search, setSearch] = useState('');

  useEffect(() => {
    Promise.all([
      supabase.from('people').select('id, full_name, home_party, candidacies(id, party_code, status)').order('full_name'),
      supabase.from('poll_averages').select('candidacy_id, average'),
    ]).then(([peopleResult, pollsResult]) => {
      if (peopleResult.error) {
        setError(peopleResult.error.message);
        return;
      }
      const averages = new Map((pollsResult.data ?? []).map((p) => [p.candidacy_id, p.average]));
      setPeople(
        peopleResult.data.map((p) => ({
          id: p.id,
          fullName: p.full_name,
          homeParty: p.home_party,
          candidacies: p.candidacies.map((c) => ({
            id: c.id,
            party: c.party_code,
            status: c.status,
            pollAverage: averages.get(c.id) ?? null,
          })),
        }))
      );
    });
  }, []);

  const query = normalize(search.trim());
  const results = useMemo(
    () => (query ? (people ?? []).filter((p) => normalize(p.fullName).includes(query)) : []),
    [people, query]
  );

  // The same number of leaders for each party, by polling average within that party's primary.
  const leaders = useMemo(
    () =>
      ['D', 'R'].map((party) => ({
        party,
        rows: (people ?? [])
          .map((p) => ({ name: p.fullName, average: p.candidacies.find((c) => c.party === party)?.pollAverage ?? null }))
          .filter((row) => row.average != null)
          .sort((a, b) => b.average! - a.average!)
          .slice(0, LEADERS_PER_PARTY),
      })),
    [people]
  );

  return (
    <Screen>
      <TextField
        placeholder="Search for a candidate"
        autoCorrect={false}
        autoCapitalize="words"
        value={search}
        onChangeText={setSearch}
      />

      {error && <ThemedText themeColor="textSecondary">Could not load candidates: {error}</ThemedText>}
      {!people && !error && <ActivityIndicator />}

      {query ? (
        results.length > 0 ? (
          results.map((person) => <PersonCard key={person.id} person={person} />)
        ) : (
          <ThemedText themeColor="textSecondary">No candidates match “{search.trim()}”.</ThemedText>
        )
      ) : (
        people && (
          <Card>
            <ThemedText type="subtitle">Leading the primary polls</ThemedText>
            {leaders.map(({ party, rows }) => (
              <View key={party} style={styles.leaderGroup}>
                <ThemedText type="smallBold">{PARTY_NAMES[party]} primary</ThemedText>
                {rows.length === 0 && (
                  <ThemedText type="small" themeColor="textSecondary">
                    No recent polls yet.
                  </ThemedText>
                )}
                {rows.map((row, index) => (
                  <View key={row.name} style={styles.leaderRow}>
                    <ThemedText style={styles.cardText}>
                      {index + 1}. {row.name}
                    </ThemedText>
                    <ThemedText themeColor="textSecondary">{row.average}%</ThemedText>
                  </View>
                ))}
              </View>
            ))}
            <ThemedText type="small" themeColor="textSecondary">
              Averages of recent national primary polls listed on Wikipedia.
            </ThemedText>
          </Card>
        )
      )}
    </Screen>
  );
}

const styles = StyleSheet.create({
  card: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.two,
  },
  cardText: {
    flex: 1,
    gap: Spacing.half,
  },
  parties: {
    flexDirection: 'row',
    gap: Spacing.one,
  },
  party: {
    width: Spacing.five,
    alignItems: 'center',
    borderRadius: Spacing.two,
  },
  leaderGroup: {
    gap: Spacing.one,
    marginTop: Spacing.two,
  },
  leaderRow: {
    flexDirection: 'row',
    gap: Spacing.two,
  },
});
