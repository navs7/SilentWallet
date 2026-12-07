import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
