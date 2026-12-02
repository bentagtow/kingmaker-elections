import { type Href, router } from 'expo-router';
import { useState } from 'react';

import { Button } from '@/components/button';
import { ChoiceGroup } from '@/components/choice-group';
import { Card, Screen } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type MockSettings = {
  preset: string;
  teams: number;
  rosterSize: number;
  pickSeconds: number;
  draftSlot: number | 'random';
};

const SETTINGS_KEY = 'kingmaker.mockSettings';
const DEFAULTS: MockSettings = { preset: 'open', teams: 6, rosterSize: 5, pickSeconds: 60, draftSlot: 'random' };

const range = (from: number, to: number) =>
  Array.from({ length: to - from + 1 }, (_, i) => ({ label: String(from + i), value: from + i }));

// Last-used settings are a per-device convenience, so storage failures just fall back to defaults.
function loadSettings(): MockSettings {
  try {
    const saved = localStorage.getItem(SETTINGS_KEY);
    return saved ? { ...DEFAULTS, ...JSON.parse(saved) } : DEFAULTS;
  } catch {
    return DEFAULTS;
  }
}

function saveSettings(settings: MockSettings) {
  try {
    localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings));
  } catch {
    // Not worth interrupting a draft over.
  }
}

export default function NewMockDraftScreen() {
  const [settings, setSettings] = useState(loadSettings);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const update = (changes: Partial<MockSettings>) => setSettings((current) => ({ ...current, ...changes }));

  async function start() {
    setBusy(true);
    setError(null);
    saveSettings(settings);
    const { data, error } = await supabase.rpc('create_mock_draft', {
      p_teams: settings.teams,
      p_roster_size: settings.rosterSize,
      p_pick_seconds: settings.pickSeconds,
      p_preset: settings.preset,
      p_draft_slot: settings.draftSlot === 'random' ? undefined : settings.draftSlot,
    });
    setBusy(false);
    if (error) setError(errorMessage(error));
    else router.replace(`/league/${data}/draft` as Href);
  }

  return (
    <Screen>
      <Card>
        <ThemedText themeColor="textSecondary">Practice against computer teams. Nothing counts.</ThemedText>
        <ChoiceGroup
          label="Who can be drafted"
          value={settings.preset}
          onChange={(preset) => update({ preset })}
          choices={[
            { label: 'Everyone (declare a party)', value: 'open' },
            { label: 'Democrats only', value: 'democrats' },
            { label: 'Republicans only', value: 'republicans' },
          ]}
        />
        <ChoiceGroup
          label="Teams"
          value={settings.teams}
          onChange={(teams) =>
            update({
              teams,
              draftSlot: settings.draftSlot !== 'random' && settings.draftSlot > teams ? 'random' : settings.draftSlot,
            })
          }
          choices={range(1, 8)}
        />
        <ChoiceGroup
          label="Picks per team"
          value={settings.rosterSize}
          onChange={(rosterSize) => update({ rosterSize })}
          choices={range(2, 10)}
        />
        <ChoiceGroup
          label="Time per pick"
          value={settings.pickSeconds}
          onChange={(pickSeconds) => update({ pickSeconds })}
          choices={[
            { label: '30s', value: 30 },
            { label: '60s', value: 60 },
            { label: '90s', value: 90 },
            { label: '2 min', value: 120 },
          ]}
        />
        <ChoiceGroup<number | 'random'>
          label="Your draft position"
          value={settings.draftSlot}
          onChange={(draftSlot) => update({ draftSlot })}
          choices={[{ label: 'Random', value: 'random' }, ...range(1, settings.teams)]}
        />
      </Card>

      {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
      <Button label="Start mock draft" busy={busy} onPress={start} />
    </Screen>
  );
}
