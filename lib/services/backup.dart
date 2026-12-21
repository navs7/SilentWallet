import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import '../core/repo.dart';

// Zipping and encrypting take seconds, so they run in a background isolate to
// keep the screen alive. Top-level functions, so the isolate gets only their
// arguments (the Repo and its database cannot be sent).

Future<Uint8List> _pack(
  Map<String, TransferableTypedData> files,
  String password,
) => Isolate.run(() {
  final archive = Archive();
  for (final e in files.entries) {
    final bytes = e.value.materialize().asUint8List();
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return encryptBackup(ZipEncoder().encode(archive), password);
});

/// A receipt must be a bare file name: `../x` would write outside the folder.
void _checkName(String name) {
  if (name.isEmpty || name == '.' || name == '..' || p.basename(name) != name) {
    throw BadBackupException('This backup has an unsafe file name.');
  }
}

Future<({Map<String, dynamic> data, Map<String, Uint8List> receipts})> _unpack(
  List<int> file,
  String password,
) => Isolate.run(() async {
  final archive = ZipDecoder().decodeBytes(await decryptBackup(file, password));
  final dataFile = archive.findFile('data.json');
  if (dataFile == null) {
    throw BadBackupException('Backup is missing its data.');
  }
  final data = jsonDecode(
    utf8.decode(dataFile.content as List<int>),
  ) as Map<String, dynamic>;
  for (final row in data['transactions'] as List) {
    final name = (row as Map)['receipt'] as String?;
    if (name != null) _checkName(name);
  }
  final receipts = <String, Uint8List>{};
  for (final f in archive.files) {
    if (!f.isFile || !f.name.startsWith('receipts/')) continue;
    final name = f.name.substring('receipts/'.length);
    _checkName(name);
    receipts[name] = Uint8List.fromList(f.content as List<int>);
  }
  return (data: data, receipts: receipts);
});

class BackupService {
  /// Builds a password-encrypted backup (data + decrypted receipts inside the
  /// encrypted container).
  static Future<Uint8List> build(Repo repo, String password) async {
    final data = await repo.dumpAll();
    // Transferable: sending to the isolate does not copy the bytes again.
    final files = <String, TransferableTypedData>{};
    void add(String name, Uint8List bytes) =>
        files[name] = TransferableTypedData.fromList([bytes]);
    add('data.json', utf8.encode(jsonEncode({'version': 1, ...data})));
    for (final row in data['transactions'] as List) {
      final name = (row as Map)['receipt'] as String?;
      if (name == null) continue;
      final bytes = await repo.readReceipt(name);
      if (bytes != null) add('receipts/$name', bytes);
    }
    return _pack(files, password);
  }

  /// Replaces ALL current data with the backup's contents.
  static Future<void> restore(
    Repo repo,
    List<int> file,
    String password,
  ) async {
    // Everything is checked before anything is written.
    final backup = await _unpack(file, password);
    // Database first: if it fails nothing is written, so no orphan receipt files.
    await repo.restoreAll(backup.data);
    for (final e in backup.receipts.entries) {
      await repo.writeReceiptRaw(e.key, e.value);
    }
  }

  static String backupFileName() =>
      'silentwallet-backup-${DateFormat('yyyyMMdd-HHmm').format(DateTime.now())}.swbak';

  /// Plain CSV of every transaction (for spreadsheets). NOT encrypted.
  static Future<String> csv(Repo repo) async {
    String esc(String s) =>
        (s.contains(',') || s.contains('"') || s.contains('\n'))
        ? '"${s.replaceAll('"', '""')}"'
        : s;
    final fmt = DateFormat('yyyy-MM-dd');
    final b = StringBuffer(
      'Date,Type,Amount (INR),Account,To Account,Category,Note,Comment\n',
    );
    for (final t in await repo.allTx()) {
      b.writeln(
        [
          fmt.format(t.date),
          t.type.name,
          (t.amount / 100).toStringAsFixed(2),
          esc(repo.account(t.accountId)?.name ?? ''),
          esc(repo.account(t.toAccountId)?.name ?? ''),
          esc(repo.category(t.categoryId)?.name ?? ''),
          esc(t.note),
          esc(t.comment),
        ].join(','),
      );
    }
    return b.toString();
  }
}
