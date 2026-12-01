import { useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';

import { Card, LoadingScreen, MessageScreen, Screen } from '@/components/screen';
import { ThemedText } from '@/components/themed-text';
import { supabase } from '@/lib/supabase';

type SharedMock = {
  name: string;
  teams: { name: string; picks: { overall_pick: number; full_name: string; party_code: string }[] }[];
};

// A mock draft shared by link: visible without signing in.
export default function SharedMockScreen() {
  const { token } = useLocalSearchParams<{ token: string }>();
  const [mock, setMock] = useState<SharedMock | null | undefined>(undefined);

  useEffect(() => {
    supabase.rpc('get_shared_mock', { p_share_token: token }).then(({ data }) => setMock((data as SharedMock) ?? null));
  }, [token]);

  if (mock === undefined) return <LoadingScreen />;
  if (mock === null) return <MessageScreen message="This mock draft link isn't valid." />;

  return (
    <Screen>
      <ThemedText type="subtitle">{mock.name}</ThemedText>
      {mock.teams.map((team) => (
        <Card key={team.name}>
          <ThemedText type="smallBold">{team.name}</ThemedText>
          {team.picks.map((pick) => (
            <ThemedText key={pick.overall_pick} themeColor="textSecondary">
              {pick.overall_pick}. {pick.full_name} ({pick.party_code})
            </ThemedText>
          ))}
        </Card>
      ))}
    </Screen>
  );
}
