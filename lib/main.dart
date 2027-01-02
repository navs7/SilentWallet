import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/repo.dart';
import 'screens/home.dart';
import 'screens/lock_screen.dart';
import 'screens/onboarding.dart';
import 'services/budget_alerts.dart';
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
  final Repo repo;
  try {
    repo = await Repo.open();
  } catch (e) {
    runApp(_StartupError('$e'));
    return;
  }
  await Notifier.init();
  await repo.processRecurring();
  final lock = LockController(settings);
  final reminders = ReminderService(settings, repo);
  unawaited(reminders.start());
  final alerts = BudgetAlerts(repo);
  unawaited(alerts.start());
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: repo),
        ChangeNotifierProvider.value(value: lock),
        Provider<ReminderService>.value(value: reminders),
        Provider<BudgetAlerts?>.value(value: alerts),
      ],
      child: const SilentWalletApp(),
    ),
  );
}

/// Shown when the data cannot be opened, instead of a frozen launch screen.
class _StartupError extends StatelessWidget {
  final String error;
  const _StartupError(this.error);

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Silent Wallet could not open your data.',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              const Text(
                'Close the app and try again. Do not uninstall it: that deletes '
                'the data for good. If this keeps happening, your latest backup '
                'file is the way back.',
              ),
              const SizedBox(height: 16),
              SelectableText(error, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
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
      themeAnimationDuration: const Duration(milliseconds: 600),
      themeAnimationCurve: Curves.easeInOut,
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
      final alerts = context.read<BudgetAlerts?>();
      // a new month or a recurring entry may have changed the budgets
      final repo = context.read<Repo>();
      repo
          .processRecurring()
          .then((_) => repo.ensureMonths())
          .then((_) => alerts?.check());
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
