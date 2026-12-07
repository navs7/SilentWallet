import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silentwallet/core/crypto.dart';
import 'package:silentwallet/services/backup.dart';

import 'test_support.dart';

class _BackupRepo extends FakeRepo {
  final receipts = <String, Uint8List>{};
  Map<String, dynamic>? restored;

  @override
  Future<Map<String, Object?>> dumpAll() async => {
    'transactions': [
      {'id': '1', 'receipt': 'a.enc'},
    ],
  };

  @override
  Future<Uint8List?> readReceipt(String name) async => receipts[name];

  @override
  Future<void> writeReceiptRaw(String name, Uint8List jpg) async =>
      receipts[name] = jpg;

  @override
  Future<void> restoreAll(Map<String, dynamic> data) async => restored = data;
}

Future<Uint8List> _craft(String entry, String? rowReceipt) {
  final archive = Archive();
  final json = utf8.encode(
    jsonEncode({
      'transactions': [
        {'receipt': rowReceipt},
      ],
    }),
  );
  archive.addFile(ArchiveFile('data.json', json.length, json));
  archive.addFile(ArchiveFile(entry, 1, [1]));
  return encryptBackup(ZipEncoder().encode(archive), 'password1');
}

void main() {
  test('build then restore brings back data and receipts', () async {
    final from = _BackupRepo()..receipts['a.enc'] = Uint8List.fromList([7, 8]);
    final file = await BackupService.build(from, 'password1');
    final to = _BackupRepo();
    await BackupService.restore(to, file, 'password1');
    expect(to.receipts['a.enc'], [7, 8]);
    expect(to.restored!['transactions'], hasLength(1));
    // the isolate keeps the error's type, which the screen relies on
    await expectLater(
      BackupService.restore(to, file, 'wrong-password'),
      throwsA(isA<BadBackupException>()),
    );
  });

  test('unsafe receipt names are refused before anything is written', () async {
    for (final file in [
      await _craft('receipts/../silentwallet.db', null),
      await _craft('receipts/ok.enc', '../silentwallet.db'),
      await _craft('receipts/..', null),
    ]) {
      final repo = _BackupRepo();
      await expectLater(
        BackupService.restore(repo, file, 'password1'),
        throwsA(isA<BadBackupException>()),
      );
      expect(repo.receipts, isEmpty);
      expect(repo.restored, isNull);
    }
  });
}
