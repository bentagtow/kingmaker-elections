import { type Href, router } from 'expo-router';
import { useState } from 'react';

import { Button } from '@/components/button';
import { ChoiceGroup } from '@/components/choice-group';
import { Card, Screen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

const range = (from: number, to: number) =>
  Array.from({ length: to - from + 1 }, (_, i) => ({ label: String(from + i), value: from + i }));

export default function NewLeagueScreen() {
  const [name, setName] = useState('');
  const [preset, setPreset] = useState('open');
  const [maxTeams, setMaxTeams] = useState(6);
  const [rosterSize, setRosterSize] = useState(5);
  const [pickSeconds, setPickSeconds] = useState(60);
  const [missedPick, setMissedPick] = useState('autopick');
  const [emptySeats, setEmptySeats] = useState('fill_cpu');
  const [approveJoins, setApproveJoins] = useState('no');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function create() {
    setBusy(true);
    setError(null);
    const { data, error } = await supabase.rpc('create_league', {
      p_name: name.trim(),
      p_max_teams: maxTeams,
      p_roster_size: rosterSize,
      p_preset: preset,
      p_pick_seconds: pickSeconds,
      p_missed_pick: missedPick,
      p_empty_seats: emptySeats,
      p_approve_joins: approveJoins === 'yes',
    });
    setBusy(false);
    if (error) setError(errorMessage(error));
    else router.replace(`/league/${data}` as Href);
  }

  return (
    <Screen>
      <Card>
        <ThemedText type="subtitle">Basics</ThemedText>
        <TextField label="League name" placeholder="e.g. The Smoke-Filled Room" value={name} onChangeText={setName} />
        <ChoiceGroup
          label="Who can be drafted"
          value={preset}
          onChange={setPreset}
          choices={[
            { label: 'Everyone (declare a party)', value: 'open' },
            { label: 'Democrats only', value: 'democrats' },
            { label: 'Republicans only', value: 'republicans' },
          ]}
        />
      </Card>

      <Card>
        <ThemedText type="subtitle">Size</ThemedText>
        <ChoiceGroup label="Teams" value={maxTeams} onChange={setMaxTeams} choices={range(1, 8)} />
        <ChoiceGroup label="Picks per team" value={rosterSize} onChange={setRosterSize} choices={range(2, 10)} />
      </Card>

      <Card>
        <ThemedText type="subtitle">Draft</ThemedText>
        <ChoiceGroup
          label="Time per pick"
          value={pickSeconds}
          onChange={setPickSeconds}
          choices={[
            { label: '30s', value: 30 },
            { label: '60s', value: 60 },
            { label: '90s', value: 90 },
            { label: '2 min', value: 120 },
          ]}
        />
        <ChoiceGroup
          label="If someone misses a pick"
          value={missedPick}
          onChange={setMissedPick}
          choices={[
            { label: 'Pick for them', value: 'autopick' },
            { label: 'Pick for them for the rest of the draft', value: 'autopilot' },
          ]}
        />
        <ChoiceGroup
          label="Empty seats when the draft starts"
          value={emptySeats}
          onChange={setEmptySeats}
          choices={[
            { label: 'Fill with computer teams', value: 'fill_cpu' },
            { label: 'Shrink to who joined', value: 'shrink' },
          ]}
        />
        <ChoiceGroup
          label="Approve each player who joins"
          value={approveJoins}
          onChange={setApproveJoins}
          choices={[
            { label: 'No', value: 'no' },
            { label: 'Yes', value: 'yes' },
          ]}
        />
      </Card>

      {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
      <Button label="Create league" busy={busy} disabled={!name.trim()} onPress={create} />
    </Screen>
  );
}
