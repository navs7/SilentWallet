import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:silentwallet/screens/lock_screen.dart';
import 'package:silentwallet/services/lock.dart';
import 'package:silentwallet/services/settings.dart';

void main() {
  testWidgets('the lock covers pushed pages and back leaves the app', (
    t,
  ) async {
    var exits = 0;
    var taps = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    SharedPreferences.setMockInitialValues({'lock': true});
    final lock = LockController(await Settings.load())..locked = false;
    addTearDown(lock.dispose);
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: lock,
        child: MaterialApp(
          builder: (_, child) => LockOverlay(child: child!),
          home: const Scaffold(),
        ),
      ),
    );
    t
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              body: TextButton(
                onPressed: () => taps++,
                child: const Text('SECRET'),
              ),
            ),
          ),
        );
    await t.pumpAndSettle();

    lock.lockNow();
    await t.pumpAndSettle();
    expect(find.text('Locked'), findsOneWidget);
    await t.tap(find.text('SECRET'), warnIfMissed: false);
    expect(taps, 0);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(exits, 1);
    expect(find.text('SECRET'), findsOneWidget); // page kept for after unlock
  });
}
