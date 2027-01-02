import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How often to ask for a backup.
enum BackupEvery {
  weekly('Weekly', 7),
  biweekly('2 weeks', 14),
  monthly('Monthly', 30);

  final String label;
  final int days;
  const BackupEvery(this.label, this.days);
}

class Settings extends ChangeNotifier {
  final SharedPreferences _p;
  Settings(this._p);

  static Future<Settings> load() async =>
      Settings(await SharedPreferences.getInstance());

  bool get lockEnabled => _p.getBool('lock') ?? false;
  bool get onboarded => _p.getBool('onboarded') ?? false;

  /// Off (the default) blocks screenshots and hides the app in recent apps.
  bool get allowScreenshots => _p.getBool('allow_screenshots') ?? false;

  /// Daily "add today's entries" reminder: on by default, 8:00 pm.
  bool get dailyReminder => _p.getBool('daily_reminder') ?? true;
  int get reminderHour => _p.getInt('reminder_hour') ?? 20;
  int get reminderMinute => _p.getInt('reminder_minute') ?? 0;

  /// Picks the order of the quirky reminder messages (random per install).
  int get reminderSeed => _p.getInt('reminder_seed') ?? 0;
  bool get reminderPermissionAsked => _p.getBool('reminder_asked') ?? false;
  bool get backupReminder => _p.getBool('reminder') ?? true;
  BackupEvery get backupEvery =>
      BackupEvery.values.asNameMap()[_p.getString('backup_every')] ??
      BackupEvery.weekly;
  DateTime? get lastBackup {
    final v = _p.getInt('last_backup');
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  ThemeMode get themeMode => switch (_p.getString('theme')) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  /// Read only: where database 7 and older kept [Repo.gullakDone].
  String? get gullakDone => _p.getString('gullak_done');

  /// Name of the chosen colour theme (a key of `palettes` in theme.dart).
  String get palette => _p.getString('palette') ?? 'green';

  Future<void> setPalette(String v) async {
    await _p.setString('palette', v);
    notifyListeners();
  }

  Future<void> setLock(bool v) async {
    await _p.setBool('lock', v);
    notifyListeners();
  }

  Future<void> setAllowScreenshots(bool v) async {
    await _p.setBool('allow_screenshots', v);
    notifyListeners();
  }

  Future<void> setDailyReminder(bool v) async {
    await _p.setBool('daily_reminder', v);
    notifyListeners();
  }

  Future<void> setReminderTime(int hour, int minute) async {
    await _p.setInt('reminder_hour', hour);
    await _p.setInt('reminder_minute', minute);
    notifyListeners();
  }

  /// Creates this install's message seed once (no listeners are notified).
  Future<void> ensureReminderSeed() async {
    if (_p.getInt('reminder_seed') == null) {
      await _p.setInt('reminder_seed', Random.secure().nextInt(1 << 30) + 1);
    }
  }

  Future<void> markReminderPermissionAsked() async {
    await _p.setBool('reminder_asked', true);
  }

  Future<void> setOnboarded() async {
    await _p.setBool('onboarded', true);
    notifyListeners();
  }

  Future<void> setBackupReminder(bool v) async {
    await _p.setBool('reminder', v);
    notifyListeners();
  }

  Future<void> setBackupEvery(BackupEvery v) async {
    await _p.setString('backup_every', v.name);
    notifyListeners();
  }

  Future<void> markBackedUp() async {
    await _p.setInt('last_backup', DateTime.now().millisecondsSinceEpoch);
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    await _p.setString('theme', m.name);
    notifyListeners();
  }

  /// True when the user should be nudged to export a backup.
  bool backupDue(bool hasData) {
    if (!hasData) return false;
    final last = lastBackup;
    return last == null ||
        DateTime.now().difference(last).inDays >= backupEvery.days;
  }
}
