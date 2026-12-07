import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/crypto.dart';
import '../core/repo.dart';
import '../services/backup.dart';
import '../services/lock.dart';
import '../services/notifications.dart';
import '../services/settings.dart';
import '../util.dart';
import 'widgets.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  String _status = '';

  Future<void> _run(String status, Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _status = status;
    });
    try {
      await job();
    } on BadBackupException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterBackup() async {
    final s = context.read<Settings>();
    await s.markBackedUp();
    if (s.backupReminder) {
      await Notifier.scheduleBackupReminder(s.backupEvery.days);
    }
  }

  Future<void> _export({required bool share}) async {
    final pw = await askPassword(
      context,
      title: 'Set a backup password',
      hint: 'This password encrypts the file. There is no way to recover it — write it down.',
      confirmField: true,
    );
    if (pw == null || !mounted) return;
    final repo = context.read<Repo>();
    final lock = context.read<LockController>();
    await _run('Encrypting backup…', () async {
      final bytes = await BackupService.build(repo, pw);
      final name = BackupService.backupFileName();
      if (share) {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/$name');
        await f.writeAsBytes(bytes, flush: true);
        final r = await lock.suspendLock(
          () => SharePlus.instance.share(
            ShareParams(files: [XFile(f.path)], text: 'Silent Wallet backup'),
          ),
        );
        try {
          await f.delete();
        } catch (_) {}
        if (r.status == ShareResultStatus.dismissed) return;
      } else {
        final uri = await lock.suspendLock(
          () => FilePicker.saveFile(
            fileName: name,
            bytes: bytes,
            dialogTitle: 'Save backup',
          ),
        );
        if (uri == null) return;
      }
      await _afterBackup();
      if (mounted) {
        toast(context, 'Backup saved. Keep the file and the password safe.');
      }
    });
  }

  Future<void> _exportCsv() async {
    if (!await confirm(
      context,
      'Export CSV?',
      'The CSV file is NOT encrypted. Anyone who gets the file can read your transactions.',
      ok: 'Export',
    )) {
      return;
    }
    if (!mounted) return;
    final repo = context.read<Repo>();
    final lock = context.read<LockController>();
    await _run('Preparing CSV…', () async {
      final text = await BackupService.csv(repo);
      final name =
          'silentwallet-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv';
      await lock.suspendLock(
        () => FilePicker.saveFile(
          fileName: name,
          bytes: Uint8List.fromList(utf8.encode(text)),
          mimeType: 'text/csv',
          dialogTitle: 'Save CSV',
        ),
      );
    });
  }

  Future<void> _import() async {
    final lock = context.read<LockController>();
    final repo = context.read<Repo>();
    final picked = await lock.suspendLock(
      () => FilePicker.pickFile(dialogTitle: 'Choose backup file'),
    );
    if (picked == null || !mounted) return;
    final pw = await askPassword(context, title: 'Backup password');
    if (pw == null || !mounted) return;
    if (!await confirm(
      context,
      'Replace all data?',
      'Restoring will ERASE everything currently in the app and replace it with the backup.',
      ok: 'Restore',
    )) {
      return;
    }
    await _run('Decrypting and restoring…', () async {
      if (picked.path == null) {
        throw BadBackupException('Could not read that file.');
      }
      final bytes = await File(picked.path!).readAsBytes();
      await BackupService.restore(repo, bytes, pw);
      if (picked.path != null) {
        try {
          await File(picked.path!).delete();
        } catch (_) {}
      }
      if (mounted) toast(context, 'Backup restored.');
    });
  }

  Future<void> _setReminder(bool v) async {
    final s = context.read<Settings>();
    await s.setBackupReminder(v);
    if (v) {
      await Notifier.requestPermission();
      await Notifier.scheduleBackupReminder(s.backupEvery.days);
    } else {
      await Notifier.cancelBackupReminder();
    }
  }

  Future<void> _setEvery(BackupEvery every) async {
    await context.read<Settings>().setBackupEvery(every);
    await Notifier.scheduleBackupReminder(every.days);
  }

  Widget _action(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => ListTile(
    leading: IconBox(icon, Theme.of(context).colorScheme.primary),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right, size: 18),
    onTap: _busy ? null : onTap,
  );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Settings>();
    final repo = context.watch<Repo>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              BackupHero(
                last: s.lastBackup,
                due: s.backupDue(repo.hasData),
                button: 'Save encrypted backup',
                onPressed: _busy ? null : () => _export(share: false),
              ),
              SettingsSection('Move your data', [
                _action(
                  Icons.share_outlined,
                  'Share encrypted backup',
                  'Send it to your computer or your own drive',
                  () => _export(share: true),
                ),
                _action(
                  Icons.restore,
                  'Restore from backup file',
                  'Replaces everything now in the app',
                  _import,
                ),
              ]),
              SettingsSection('Reminders', [
                SwitchListTile(
                  key: const Key('backup-reminder'),
                  secondary: IconBox(
                    Icons.notifications_active_outlined,
                    cs.primary,
                  ),
                  title: const Text('Backup reminder'),
                  subtitle: Text(
                    s.backupReminder
                        ? 'A local notification every ${s.backupEvery.days} days'
                        : 'Off',
                  ),
                  value: s.backupReminder,
                  onChanged: _setReminder,
                ),
                if (s.backupReminder)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SegmentedButton<BackupEvery>(
                      key: const Key('backup-every'),
                      showSelectedIcon: false,
                      segments: [
                        for (final e in BackupEvery.values)
                          ButtonSegment(value: e, label: Text(e.label)),
                      ],
                      selected: {s.backupEvery},
                      onSelectionChanged: (v) => _setEvery(v.first),
                    ),
                  ),
              ]),
              SettingsSection('Spreadsheet', [
                _action(
                  Icons.table_chart_outlined,
                  'Export CSV (unencrypted)',
                  'Not a backup: receipts are not included',
                  _exportCsv,
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
                child: Text(
                  'Silent Wallet never uploads anything. If you lose or reset this phone, only a backup file can bring your data back.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          if (_busy)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(_status),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
