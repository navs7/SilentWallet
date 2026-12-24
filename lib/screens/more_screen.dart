import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/repo.dart';
import '../services/lock.dart';
import '../services/notifications.dart';
import '../services/screen_guard.dart';
import '../services/settings.dart';
import '../theme.dart';
import '../util.dart';
import 'backup_screen.dart';
import 'color_surge.dart';
import 'widgets.dart';

const kDeveloperSite = 'https://navs-app-studio.web.app/';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  void _open(BuildContext c, Widget w) =>
      Navigator.push(c, MaterialPageRoute(builder: (_) => w));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final lock = context.read<LockController>();
    final cs = Theme.of(context).colorScheme;
    final time = TimeOfDay(hour: s.reminderHour, minute: s.reminderMinute);
    Widget icon(IconData i) => IconBox(i, cs.primary);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Text('More', style: Theme.of(context).textTheme.headlineSmall),
        ),
        BackupHero(
          last: s.lastBackup,
          due: s.backupDue(repo.hasData),
          button: 'Backup & restore',
          onPressed: () => _open(context, const BackupScreen()),
        ),
        SettingsSection('Security', [
          SwitchListTile(
            secondary: icon(Icons.lock_outline),
            title: const Text('App lock'),
            subtitle: const Text('Fingerprint / face / phone PIN'),
            value: s.lockEnabled,
            onChanged: (v) async {
              if (v) {
                if (!await lock.deviceSupported()) {
                  if (context.mounted) {
                    toast(
                      context,
                      'Set a screen lock in Android settings first.',
                    );
                  }
                  return;
                }
                // Confirm the user can actually pass the check before enabling.
                if (!await lock.unlock()) return;
              }
              await s.setLock(v);
            },
          ),
          SwitchListTile(
            secondary: icon(Icons.screenshot_outlined),
            title: const Text('Allow screenshots'),
            subtitle: const Text(
              'Off: screenshots and screen recording are blocked and the app is hidden in recent apps.',
            ),
            value: s.allowScreenshots,
            onChanged: (v) async {
              await s.setAllowScreenshots(v);
              await ScreenGuard.setSecure(!v);
            },
          ),
        ]),
        SettingsSection('Reminders', [
          SwitchListTile(
            key: const Key('daily-reminder'),
            secondary: icon(Icons.notifications_active_outlined),
            title: const Text('Daily reminder'),
            subtitle: Text(
              'At ${time.format(context)}. '
              'Skipped on days you have already added an entry.',
            ),
            value: s.dailyReminder,
            onChanged: (v) async {
              await s.setDailyReminder(v);
              if (v) {
                await Notifier.requestPermission();
                if (!await Notifier.notificationsAllowed() && context.mounted) {
                  toast(
                    context,
                    'Notifications are turned off for Silent Wallet in Android settings.',
                  );
                }
              }
            },
          ),
          if (s.dailyReminder)
            ListTile(
              key: const Key('reminder-time'),
              minTileHeight: 56, // no subtitle: keep air round the icon
              leading: icon(Icons.schedule),
              title: const Text('Reminder time'),
              trailing: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  time.format(context),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              onTap: () async {
                final t = await showTimePicker(
                  context: context,
                  initialTime: time,
                );
                if (t != null) await s.setReminderTime(t.hour, t.minute);
              },
            ),
        ]),
        SettingsSection('Appearance', [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: SegmentedButton<ThemeMode>(
              key: const Key('theme-mode'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_outlined, size: 16),
                  label: Text('System'),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined, size: 16),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined, size: 16),
                  label: Text('Dark'),
                ),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (m) {
                final dark = switch (m.first) {
                  ThemeMode.dark => true,
                  ThemeMode.light => false,
                  ThemeMode.system =>
                    MediaQuery.platformBrightnessOf(context) == Brightness.dark,
                };
                colorSurge(
                  context,
                  buildTheme(
                    dark ? Brightness.dark : Brightness.light,
                    s.palette,
                  ).colorScheme.surface,
                );
                s.setTheme(m.first);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Row(
              children: [
                for (final e in palettes.entries)
                  Expanded(
                    child: _Swatch(
                      key: Key('palette-${e.key}'),
                      palette: e.value,
                      selected: s.palette == e.key,
                      onTap: () => s.setPalette(e.key),
                    ),
                  ),
              ],
            ),
          ),
        ], dividers: false),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
          child: DefaultTextStyle.merge(
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            child: Column(
              children: [
                Icon(Icons.shield_outlined, size: 20, color: cs.primary),
                const SizedBox(height: 6),
                const Text(
                  'Silent Wallet has no internet permission, no analytics and no cloud. Data is encrypted on this phone and leaves only when you export a backup yourself.',
                ),
                const SizedBox(height: 8),
                const Text('Version 2.1.0'),
                const Divider(height: 28),
                const Text('Check out more apps from the developer'),
                TextButton.icon(
                  key: const Key('developer-site'),
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: const Text('navs-app-studio.web.app'),
                  onPressed: () async {
                    if (await ScreenGuard.openLink(kDeveloperSite)) return;
                    await Clipboard.setData(
                      const ClipboardData(text: kDeveloperSite),
                    );
                    if (context.mounted) {
                      toast(context, 'No browser found. Link copied.');
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One colour choice: a dot of the colour itself, ringed when chosen.
class _Swatch extends StatelessWidget {
  final Palette palette;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    super.key,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // the shade the app will actually use in this light or dark mode
    final color = dark ? palette.darkBrand : palette.brand;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          colorSurge(context, color);
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? color : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: selected
                      ? Icon(
                          Icons.check,
                          size: 18,
                          color: dark ? palette.darkBg : Colors.white,
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                palette.name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
