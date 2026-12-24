import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Local-only notifications (no push service, no network).
class Notifier {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static const _backupId = 1001;

  static Future<void> init() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
  }

  static Future<bool> requestPermission() async {
    try {
      final a = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return (await a?.requestNotificationsPermission()) ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Whether Android currently lets this app show notifications.
  static Future<bool> notificationsAllowed() async {
    try {
      final a = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return (await a?.areNotificationsEnabled()) ?? true;
    } catch (_) {
      return true;
    }
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'backup_reminder',
      'Backup reminders',
      channelDescription: 'Reminds you to export an encrypted backup',
      importance: Importance.defaultImportance,
    ),
  );

  /// (Re)starts the countdown; the first reminder fires [days] days from now.
  static Future<void> scheduleBackupReminder(int days) async {
    try {
      await _plugin.cancel(id: _backupId);
      await _plugin.periodicallyShowWithDuration(
        id: _backupId,
        title: 'Back up Silent Wallet',
        body: 'Your data only lives on this phone. Export a backup now.',
        repeatDurationInterval: Duration(days: days),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } catch (_) {} // a reminder must never fail the backup itself
  }

  static Future<void> cancelBackupReminder() async {
    try {
      await _plugin.cancel(id: _backupId);
    } catch (_) {}
  }

  // ---- budget alerts (ids 3000-3999) ----
  static Future<void> showBudgetAlert(int slot, String body) async {
    try {
      await _plugin.show(
        id: 3000 + slot % 1000,
        title: 'Silent Wallet',
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'budget_alerts',
            'Budget alerts',
            channelDescription: 'Tells you when a budget is nearly used up',
            importance: Importance.defaultImportance,
            visibility: NotificationVisibility.private,
          ),
        ),
      );
    } catch (_) {}
  }

  // ---- daily "add today's entries" reminder (one scheduled per day) ----
  static const _entryBase = 2000;
  static const _entrySlots = 60;

  static Future<void> cancelEntryReminders() async {
    try {
      for (var i = 0; i < _entrySlots; i++) {
        await _plugin.cancel(id: _entryBase + i);
      }
    } catch (_) {}
  }

  /// Schedules one reminder at the local time [when] (slot 0..59).
  static Future<void> scheduleEntryReminder(
    int slot,
    DateTime when,
    String body,
  ) async {
    try {
      await _plugin.zonedSchedule(
        id: _entryBase + slot,
        title: 'Silent Wallet',
        body: body,
        // an exact instant; the zone only matters for display
        scheduledDate: tz.TZDateTime.from(when.toUtc(), tz.UTC),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'entry_reminder',
            'Daily entry reminder',
            channelDescription: "Reminds you to add today's entries",
            importance: Importance.defaultImportance,
            // the whole message shows when the notification is expanded
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } catch (_) {}
  }
}
