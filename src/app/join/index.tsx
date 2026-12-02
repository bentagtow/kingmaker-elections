import { type Href, router } from 'expo-router';
import { useState } from 'react';

import { Button } from '@/components/button';
import { Card, Screen } from '@/components/screen';
import { TextField } from '@/components/text-field';
import { ThemedText } from '@/components/themed-text';

export default function JoinWithCodeScreen() {
  const [code, setCode] = useState('');

  return (
    <Screen>
      <Card>
        <ThemedText type="subtitle">Join a league</ThemedText>
        <ThemedText themeColor="textSecondary">Enter the invite code your commissioner shared.</ThemedText>
        <TextField
          placeholder="Invite code"
          autoCapitalize="none"
          autoCorrect={false}
          value={code}
          onChangeText={setCode}
        />
        <Button
          label="Continue"
          disabled={!code.trim()}
          onPress={() => router.push(`/join/${code.trim()}` as Href)}
        />
      </Card>
    </Screen>
  );
}
