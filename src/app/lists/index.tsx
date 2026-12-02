import { type Href, Link, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet } from 'react-native';

import { Button } from '@/components/button';
import { Card, Screen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';
import { useSession } from '@/hooks/use-session';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

export default function DraftListsScreen() {
  const { session } = useSession();
  const [lists, setLists] = useState<{ id: string; name: string }[]>([]);
  const [name, setName] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useFocusEffect(
    useCallback(() => {
      supabase
        .from('draft_lists')
        .select('id, name')
        .order('created_at')
        .then(({ data }) => setLists(data ?? []));
    }, [])
  );

  // A new list starts as a copy of the default rankings, ready to reorder.
  async function createList() {
    if (!session) return;
    setBusy(true);
    setError(null);
    const { data: list, error } = await supabase
      .from('draft_lists')
      .insert({ owner_id: session.user.id, name: name.trim() })
      .select('id')
      .single();
    if (error) {
      setBusy(false);
      setError(errorMessage(error));
      return;
    }
    const { data: rankings } = await supabase.from('candidacy_rankings').select('candidacy_id, default_rank').order('default_rank');
    const { error: itemsError } = await supabase
      .from('draft_list_items')
      .insert((rankings ?? []).map((r, i) => ({ list_id: list.id, candidacy_id: r.candidacy_id!, rank: i + 1 })));
    setBusy(false);
    if (itemsError) setError(errorMessage(itemsError));
    else router.push(`/lists/${list.id}` as Href);
  }

  return (
    <Screen>
      <Card>
        <ThemedText type="subtitle">Your draft lists</ThemedText>
        <ThemedText themeColor="textSecondary">
          Rank candidates your way. If you miss a pick, autodraft uses the list you choose in the draft room.
        </ThemedText>
        {lists.length === 0 && <ThemedText themeColor="textSecondary">No lists yet.</ThemedText>}
        {lists.map((list) => (
          <Link key={list.id} href={`/lists/${list.id}` as Href} asChild>
            <Pressable style={({ pressed }) => pressed && styles.pressed}>
              <ThemedView type="backgroundSelected" style={styles.row}>
                <ThemedText>{list.name}</ThemedText>
              </ThemedView>
            </Pressable>
          </Link>
        ))}
      </Card>

      <Card>
        <ThemedText type="subtitle">New list</ThemedText>
        <TextField placeholder="List name" value={name} onChangeText={setName} />
        {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
        <Button label="Create list" busy={busy} disabled={!name.trim()} onPress={createList} />
      </Card>
    </Screen>
  );
}

const styles = StyleSheet.create({
  row: {
    padding: Spacing.three,
    borderRadius: Spacing.three,
  },
  pressed: {
    opacity: 0.7,
  },
});
