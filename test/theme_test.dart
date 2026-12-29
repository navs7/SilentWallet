import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:silentwallet/screens/tx_edit.dart' show budgetFill;
import 'package:silentwallet/services/settings.dart';
import 'package:silentwallet/theme.dart';

void main() {
  for (final b in Brightness.values) {
    testWidgets('the page title is readable in the ${b.name} theme', (t) async {
      final theme = buildTheme(b);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(appBar: AppBar(title: const Text('Title'))),
        ),
      );
      final shown = DefaultTextStyle.of(t.element(find.text('Title'))).style;
      expect(shown.color, theme.colorScheme.onSurface);
    });
  }

  for (final name in palettes.keys) {
    for (final b in Brightness.values) {
      test('$name, ${b.name}: text and buttons are readable', () {
        final theme = buildTheme(b, name);
        final cs = theme.colorScheme;
        final extra = theme.extension<AppColors>()!;
        for (final (fg, bg) in [
          (cs.onSurface, cs.surface),
          (cs.onSurfaceVariant, cs.surface),
          (cs.onSurfaceVariant, cs.surfaceContainer),
          (cs.primary, cs.surface),
          (cs.primary, cs.surfaceContainer),
          (cs.onPrimary, cs.primary),
          (cs.onPrimaryContainer, cs.primaryContainer),
          (extra.income, cs.surfaceContainer),
          (Colors.white, extra.hero),
          (extra.warning, cs.surfaceContainer),
          (AppColors.heroWarning, extra.hero),
          (AppColors.heroOver, extra.hero),
          // the label on the filled part of the Add screen's budget pill
          (
            cs.onSurface,
            budgetFill(1, cs.primary, cs.surfaceContainer).colors[0],
          ),
          (cs.error, budgetFill(1, cs.error, cs.surfaceContainer).colors[0]),
          (
            extra.warning,
            budgetFill(1, extra.warning, cs.surfaceContainer).colors[0],
          ),
        ]) {
          final a = fg.computeLuminance(), c = bg.computeLuminance();
          final ratio = a > c
              ? (a + 0.05) / (c + 0.05)
              : (c + 0.05) / (a + 0.05);
          expect(ratio, greaterThanOrEqualTo(4.5), reason: '$fg on $bg');
        }
      });
    }
  }

  test('an unknown colour theme falls back to green', () {
    expect(
      buildTheme(Brightness.light, 'gone').colorScheme.primary,
      palettes[kDefaultPalette]!.brand,
    );
  });

  test('the chosen colour theme is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await Settings.load();
    expect(s.palette, kDefaultPalette);
    await s.setPalette('plum');
    expect((await Settings.load()).palette, 'plum');
  });
}
