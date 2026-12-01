import { DarkTheme, DefaultTheme, Stack, ThemeProvider } from 'expo-router';
import * as SplashScreen from 'expo-splash-screen';
import { useEffect } from 'react';
import { useColorScheme } from 'react-native';

import { AccountButton } from '@/components/account-button';
import { SessionProvider, useSession } from '@/hooks/use-session';

SplashScreen.preventAutoHideAsync();

// Screens opened directly from a link (like an invite) get the tabs underneath, so Back goes home.
export const unstable_settings = {
  anchor: '(tabs)',
};

function RootNavigator() {
  const { session, loading } = useSession();

  useEffect(() => {
    if (!loading) SplashScreen.hideAsync();
  }, [loading]);

  if (loading) return null;

  return (
    <Stack>
      <Stack.Screen
        name="(tabs)"
        options={{ title: 'Kingmaker', headerRight: () => <AccountButton /> }}
      />
      <Stack.Screen name="join/index" options={{ title: 'Join a league' }} />
      <Stack.Screen name="join/[code]" options={{ title: 'Join a league' }} />
      <Stack.Screen name="mock/[token]" options={{ title: 'Mock draft' }} />
      <Stack.Screen name="sign-in" options={{ title: 'Sign in' }} />
      <Stack.Protected guard={!!session}>
        <Stack.Screen name="league/new" options={{ title: 'Create a league' }} />
        <Stack.Screen name="league/[id]/index" options={{ title: 'League' }} />
        <Stack.Screen name="league/[id]/draft" options={{ title: 'Draft' }} />
        <Stack.Screen name="mock/new" options={{ title: 'Mock draft' }} />
        <Stack.Screen name="lists/index" options={{ title: 'Draft lists' }} />
        <Stack.Screen name="lists/[id]" options={{ title: 'Draft list' }} />
      </Stack.Protected>
    </Stack>
  );
}

export default function RootLayout() {
  const colorScheme = useColorScheme();

  return (
    <ThemeProvider value={colorScheme === 'dark' ? DarkTheme : DefaultTheme}>
      <SessionProvider>
        <RootNavigator />
      </SessionProvider>
    </ThemeProvider>
  );
}
