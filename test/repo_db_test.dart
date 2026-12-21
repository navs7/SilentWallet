import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/core/repo.dart';
import 'package:silentwallet/services/backup.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The real SQL (balances, restore) on plain SQLite. The app itself uses
// SQLCipher, but the statements are the same.

Future<Repo> _repo(Directory receipts) async {
  final db = await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      singleInstance: false, // every test gets its own empty database
      version: 3,
      onCreate: (db, v) => Repo.createSchema(db),
    ),
  );
  final repo = Repo.withDb(db, receipts, List.filled(32, 7));
  await repo.reload();
  return repo;
}

Map<String, Object?> _tx(
  String id,
  String type,
  int amount,
  String from, {
  String? to,
}) => {
  'id': id,
  'type': type,
  'amount': amount,
  'account_id': from,
  'to_account_id': to,
  'date': 1000,
};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('sw_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('balances: opening + income - expense, transfers move money', () async {
    final repo = await _repo(dir);
    await repo.db.delete('accounts');
    for (final a in [('a', 5000), ('b', 0)]) {
      await repo.db.insert('accounts', {
        'id': a.$1,
        'name': a.$1,
        'type': 'Cash',
        'opening_balance': a.$2,
      });
    }
    for (final t in [
      _tx('1', 'income', 10000, 'a'),
      _tx('2', 'expense', 2500, 'a'),
      _tx('3', 'transfer', 3000, 'a', to: 'b'),
      _tx('4', 'expense', 500, 'b'),
    ]) {
      await repo.db.insert('transactions', t);
    }
    await repo.reload();
    expect(await repo.balances(), {'a': 9500, 'b': 2500});
  });

  test('an old backup (no comment, no default flag) still restores', () async {
    final repo = await _repo(dir);
    await repo.restoreAll({
      'accounts': [
        {
          'id': 'a',
          'name': 'Bank',
          'type': 'Bank',
          'opening_balance': 0,
          'archived': 0,
        },
      ],
      'categories': [
        {
          'id': 'c',
          'name': 'Food',
          'icon': 'restaurant',
          'color': 1,
          'kind': 'expense',
          'is_custom': 0,
        },
      ],
      'transactions': [_tx('1', 'expense', 100, 'a')],
      'recurring': [],
    });
    expect(repo.accounts.single.name, 'Bank');
    expect(repo.accounts.single.isDefault, isFalse);
    expect((await repo.allTx()).single.comment, '');
  });

  test('a bad backup leaves the current data alone', () async {
    final repo = await _repo(dir);
    final before = repo.accounts.length;
    await expectLater(
      repo.restoreAll({
        'accounts': [
          {'id': 'x', 'name': 'X', 'type': 'Cash', 'no_such_column': 1},
        ],
        'categories': [],
        'transactions': [],
        'recurring': [],
      }),
      throwsA(anything),
    );
    await repo.reload();
    expect(repo.accounts.length, before); // rolled back, not emptied
  });

  test('backup file round trip restores rows and receipts', () async {
    final from = await _repo(dir);
    final name = await from.saveReceipt(Uint8List.fromList([1, 2, 3]));
    await from.saveTx(
      Tx(
        id: 't1',
        type: TxType.expense,
        amount: 100,
        accountId: from.accounts.first.id,
        date: DateTime(2026, 1, 1),
        receipt: name,
      ),
    );
    final file = await BackupService.build(from, 'password1');

    final dir2 = Directory.systemTemp.createTempSync('sw_test2');
    addTearDown(() => dir2.deleteSync(recursive: true));
    final to = await _repo(dir2);
    await BackupService.restore(to, file, 'password1');
    expect((await to.allTx()).single.receipt, name);
    expect(await to.readReceipt(name), [1, 2, 3]);
  });
}
