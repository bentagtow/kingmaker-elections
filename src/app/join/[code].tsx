import { type Href, router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';

import { Button } from '@/components/button';
import { Card, LoadingScreen, MessageScreen, Screen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';
import { useSession } from '@/hooks/use-session';
import { errorMessage } from '@/lib/errors';
import { supabase } from '@/lib/supabase';

type Preview = { league_name: string; commissioner_name: string; open_seats: number };

export default function JoinLeagueScreen() {
  const { code } = useLocalSearchParams<{ code: string }>();
  const { session } = useSession();
  const [preview, setPreview] = useState<Preview | null | undefined>(undefined);
  // Members can read their own leagues, so finding it here means you're already in.
  const [memberLeagueId, setMemberLeagueId] = useState<string | null>(null);
  const [teamName, setTeamName] = useState('');
  const [busy, setBusy] = useState(false);
  const [requested, setRequested] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    supabase.rpc('league_preview', { p_invite_code: code }).then(({ data }) => setPreview(data?.[0] ?? null));
  }, [code]);

  useEffect(() => {
    if (!session) return;
    supabase
      .from('leagues')
      .select('id')
      .eq('invite_code', code)
      .maybeSingle()
      .then(({ data }) => setMemberLeagueId(data?.id ?? null));
  }, [code, session]);

  async function join() {
    setBusy(true);
    setError(null);
    const { data, error } = await supabase.rpc('join_league', {
      p_invite_code: code,
      p_team_name: teamName.trim() || undefined,
    });
    if (error) {
      setBusy(false);
      setError(errorMessage(error));
      return;
    }
    if (data === 'requested') {
      setBusy(false);
      setRequested(true);
      return;
    }
    const { data: league } = await supabase.from('leagues').select('id').eq('invite_code', code).single();
    setBusy(false);
    router.replace((league ? `/league/${league.id}` : '/') as Href);
  }

  if (preview === undefined) return <LoadingScreen />;
  if (preview === null) return <MessageScreen message="That invite link isn't valid. Ask your commissioner for a new one." />;

  return (
    <Screen>
      <Card>
        <ThemedText type="subtitle">{preview.league_name}</ThemedText>
        <ThemedText themeColor="textSecondary">Commissioner: {preview.commissioner_name}</ThemedText>
        <ThemedText themeColor="textSecondary">
          {preview.open_seats > 0 ? `${preview.open_seats} open seats` : 'This league is full'}
        </ThemedText>
      </Card>

      {memberLeagueId ? (
        <Card>
          <ThemedText>You&apos;re already in this league.</ThemedText>
          <Button label="Open league" onPress={() => router.replace(`/league/${memberLeagueId}` as Href)} />
        </Card>
      ) : requested ? (
        <Card>
          <ThemedText>Request sent. You&apos;ll be added once the commissioner approves it.</ThemedText>
        </Card>
      ) : session ? (
        <Card>
          <TextField label="Team name (optional)" placeholder="Your team name" value={teamName} onChangeText={setTeamName} />
          {error && <ThemedText themeColor="textSecondary">{error}</ThemedText>}
          <Button label="Join league" busy={busy} disabled={preview.open_seats <= 0} onPress={join} />
        </Card>
      ) : (
        <Button label="Sign in to join" onPress={() => router.push('/sign-in')} />
      )}
    </Screen>
  );
}
