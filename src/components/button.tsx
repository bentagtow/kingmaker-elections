import { ActivityIndicator, Pressable, StyleSheet, type PressableProps } from 'react-native';

import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';

type ButtonProps = Omit<PressableProps, 'children' | 'style'> & {
  label: string;
  variant?: 'primary' | 'secondary';
  busy?: boolean;
};

export function Button({ label, variant = 'primary', busy, disabled, ...rest }: ButtonProps) {
  const inactive = disabled || busy;

  return (
    <Pressable
      disabled={inactive}
      style={({ pressed }) => [pressed && styles.pressed, inactive && styles.inactive]}
      {...rest}>
      <ThemedView
        type={variant === 'primary' ? 'backgroundSelected' : 'backgroundElement'}
        style={styles.button}>
        {busy ? (
          <ActivityIndicator />
        ) : (
          <ThemedText type={variant === 'primary' ? 'default' : 'small'}>{label}</ThemedText>
        )}
      </ThemedView>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  button: {
    alignItems: 'center',
    padding: Spacing.three,
    borderRadius: Spacing.three,
  },
  pressed: {
    opacity: 0.7,
  },
  inactive: {
    opacity: 0.5,
  },
});
