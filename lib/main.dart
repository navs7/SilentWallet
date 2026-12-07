import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/repo.dart';
import 'screens/home.dart';
import 'screens/lock_screen.dart';
import 'screens/onboarding.dart';
import 'services/lock.dart';
import 'services/notifications.dart';
import 'services/reminders.dart';
import 'services/screen_guard.dart';
import 'services/settings.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await Settings.load();
  await ScreenGuard.setSecure(!settings.allowScreenshots);
  final repo = await Repo.open();
  await Notifier.init();
  await repo.processRecurring();
  final lock = LockController(settings);
  final reminders = ReminderService(settings, repo);
  unawaited(reminders.start());
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: repo),
        ChangeNotifierProvider.value(value: lock),
        Provider<ReminderService>.value(value: reminders),
      ],
      child: const SilentWalletApp(),
    ),
  );
}

class SilentWalletApp extends StatelessWidget {
  const SilentWalletApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return MaterialApp(
      title: 'Silent Wallet',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, settings.palette),
      darkTheme: buildTheme(Brightness.dark, settings.palette),
      themeMode: settings.themeMode,
      // The lock sits above the Navigator, so it covers pushed pages too.
      builder: (context, child) =>
          compactText(context, LockOverlay(child: child!)),
      home: const _Gate(),
    );
  }
}

class _Gate extends StatefulWidget {
  const _Gate();
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<Repo>().processRecurring();
      context.read<ReminderService>().refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    if (!settings.onboarded) return const OnboardingScreen();
    return const HomeScreen();
  }
}
