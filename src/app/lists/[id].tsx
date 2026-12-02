import { router, Stack, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { FlatList, Pressable, StyleSheet, View } from 'react-native';

import { Button } from '@/components/button';
import { LoadingScreen } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { MaxContentWidth, Spacing } from '@/constants/theme';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type Item = { candidacyId: string; rank: number; starred: boolean; hidden: boolean; label: string };

function SmallButton({ label, onPress, active }: { label: string; onPress: () => void; active?: boolean }) {
  return (
    <Pressable onPress={onPress} style={({ pressed }) => pressed && styles.pressed}>
      <ThemedView type={active ? 'backgroundSelected' : 'background'} style={styles.smallButton}>
        <ThemedText type="small" themeColor={active ? 'text' : 'textSecondary'}>
          {label}
        </ThemedText>
      </ThemedView>
    </Pressable>
  );
}

export default function DraftListScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const [name, setName] = useState('');
  const [items, setItems] = useState<Item[] | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [listResult, itemsResult] = await Promise.all([
      supabase.from('draft_lists').select('name').eq('id', id).maybeSingle(),
      supabase
        .from('draft_list_items')
        .select('candidacy_id, rank, starred, hidden, candidacies(party_code, people(full_name))')
        .eq('list_id', id)
        .order('rank'),
    ]);
    setName(listResult.data?.name ?? 'Draft list');
    setItems(
      (itemsResult.data ?? []).map((item) => ({
        candidacyId: item.candidacy_id,
        rank: item.rank,
        starred: item.starred,
        hidden: item.hidden,
        label: `${item.candidacies?.people?.full_name} (${item.candidacies?.party_code})`,
      }))
    );
  }, [id]);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load])
  );

  async function update(candidacyId: string, changes: Partial<{ rank: number; starred: boolean; hidden: boolean }>) {
    const { error } = await supabase.from('draft_list_items').update(changes).eq('list_id', id).eq('candidacy_id', candidacyId);
    if (error) setError(errorMessage(error));
  }

  // Moving swaps ranks with the neighbor, then reloads.
  async function move(index: number, direction: -1 | 1) {
    if (!items) return;
    const other = items[index + direction];
    const current = items[index];
    if (!other) return;
    await update(current.candidacyId, { rank: other.rank });
    await update(other.candidacyId, { rank: current.rank });
    await load();
  }

  if (!items) return <LoadingScreen />;

  return (
    <ThemedView style={styles.container}>
      <Stack.Screen options={{ title: name }} />
      <FlatList
        style={styles.list}
        contentContainerStyle={styles.listContent}
        data={items}
        keyExtractor={(item) => item.candidacyId}
        ListHeaderComponent={
          <ThemedText themeColor="textSecondary" style={styles.hint}>
            Move candidates up or down. Hidden candidates are never autodrafted.
          </ThemedText>
        }
        ListFooterComponent={
          <View style={styles.footer}>
            {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
            <Button
              label={confirmDelete ? 'Tap again to delete this list' : 'Delete list'}
              variant="secondary"
              onPress={async () => {
                if (!confirmDelete) {
                  setConfirmDelete(true);
                  return;
                }
                const { error } = await supabase.from('draft_lists').delete().eq('id', id);
                if (error) setError(errorMessage(error));
                else router.back();
              }}
            />
          </View>
        }
        renderItem={({ item, index }) => (
          <ThemedView type="backgroundElement" style={[styles.row, item.hidden && styles.hidden]}>
            <ThemedText type="small" themeColor="textSecondary" style={styles.rank}>
              {index + 1}
            </ThemedText>
            <ThemedText style={styles.flex}>
              {item.starred ? '★ ' : ''}
              {item.label}
            </ThemedText>
            <SmallButton label="↑" onPress={() => move(index, -1)} />
            <SmallButton label="↓" onPress={() => move(index, 1)} />
            <SmallButton
              label="★"
              active={item.starred}
              onPress={async () => {
                await update(item.candidacyId, { starred: !item.starred });
                await load();
              }}
            />
            <SmallButton
              label={item.hidden ? 'Hidden' : 'Hide'}
              active={item.hidden}
              onPress={async () => {
                await update(item.candidacyId, { hidden: !item.hidden });
                await load();
              }}
            />
          </ThemedView>
        )}
      />
    </ThemedView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    alignItems: 'center',
  },
  list: {
    width: '100%',
    maxWidth: MaxContentWidth,
  },
  listContent: {
    padding: Spacing.three,
    gap: Spacing.two,
  },
  hint: {
    marginBottom: Spacing.two,
  },
  footer: {
    marginTop: Spacing.three,
    gap: Spacing.two,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: Spacing.two,
    paddingLeft: Spacing.three,
    borderRadius: Spacing.three,
    gap: Spacing.two,
  },
  hidden: {
    opacity: 0.5,
  },
  rank: {
    width: Spacing.five,
  },
  flex: {
    flex: 1,
  },
  smallButton: {
    paddingVertical: Spacing.one,
    paddingHorizontal: Spacing.two,
    borderRadius: Spacing.two,
  },
  pressed: {
    opacity: 0.7,
  },
});
