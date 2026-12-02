import { Pressable, StyleSheet, View } from 'react-native';

import { ThemedText } from '@/components/themed-text';
import { ThemedView } from '@/components/themed-view';
import { Spacing } from '@/constants/theme';

type Choice<T> = { label: string; value: T };

type ChoiceGroupProps<T> = {
  label?: string;
  choices: Choice<T>[];
  value: T;
  onChange: (value: T) => void;
};

export function ChoiceGroup<T extends string | number>({ label, choices, value, onChange }: ChoiceGroupProps<T>) {
  return (
    <View style={styles.group}>
      {label && <ThemedText type="smallBold">{label}</ThemedText>}
      <View style={styles.choices}>
        {choices.map((choice) => {
          const selected = choice.value === value;
          return (
            <Pressable key={String(choice.value)} onPress={() => onChange(choice.value)}>
              <ThemedView type={selected ? 'backgroundSelected' : 'backgroundElement'} style={styles.choice}>
                <ThemedText type={selected ? 'smallBold' : 'small'} themeColor={selected ? 'text' : 'textSecondary'}>
                  {choice.label}
                </ThemedText>
              </ThemedView>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  group: {
    gap: Spacing.two,
  },
  choices: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: Spacing.two,
  },
  choice: {
    paddingVertical: Spacing.two,
    paddingHorizontal: Spacing.three,
    borderRadius: Spacing.three,
  },
});
