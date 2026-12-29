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
      version: Repo.schemaVersion,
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

  test('upgrading a version 3 database adds budgets, keeps data', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    // the version 3 schema is today's without the budgets table
    await Repo.createSchema(db);
    await db.execute('DROP TABLE budgets');
    await db.execute('ALTER TABLE recurring DROP COLUMN on_first');
    await Repo.upgradeSchema(db, 3, Repo.schemaVersion);
    final repo = Repo.withDb(db, dir, List.filled(32, 7));
    await repo.saveBudget(Budget(id: 'b', amount: 500));
    expect(repo.budgets.single.isOverall, isTrue);
    expect(repo.accounts.single.name, 'Cash');
  });

  Map<String, Object?> oldRule(String id, DateTime due) => {
    'id': id,
    'title': 'Rent',
    'type': 'expense',
    'amount': 500,
    'account_id': 'a',
    'frequency': 'monthly',
    'next_due': due.millisecondsSinceEpoch,
    'anchor_day': due.day,
    'active': 1,
  };

  test('upgrading a version 4 database keeps rules, switched off', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await Repo.createSchema(db);
    await db.execute('ALTER TABLE recurring DROP COLUMN on_first');
    await db.insert('recurring', oldRule('r', DateTime(2030)));
    await Repo.upgradeSchema(db, 4, Repo.schemaVersion);
    final repo = Repo.withDb(db, dir, List.filled(32, 7));
    await repo.reload();
    expect(repo.recurring.single.onFirst, isFalse);
  });

  test('an old backup with a recurring rule restores', () async {
    final repo = await _repo(dir);
    await repo.restoreAll({
      'accounts': [],
      'categories': [],
      'transactions': [],
      'recurring': [oldRule('r', DateTime(2030))],
    });
    expect(repo.recurring.single.onFirst, isFalse);
  });

  test('an on-the-1st rule posts once, dated its due day', () async {
    final repo = await _repo(dir);
    final now = DateTime.now();
    final due = DateTime(now.year, now.month + 1, 0); // last day of this month
    await repo.saveRecurring(
      Recurring(
        id: 'r',
        title: 'Rent',
        type: TxType.expense,
        amount: 500,
        accountId: repo.accounts.first.id,
        frequency: Frequency.monthly,
        nextDue: due,
        anchorDay: due.day,
        onFirst: true,
      ),
    );
    expect(await repo.processRecurring(), 1);
    expect(await repo.processRecurring(), 0);
    final tx = (await repo.allTx()).single;
    expect(tx.date, due);
    expect(repo.category(tx.categoryId)?.name, 'Other');
  });

  test('a backup from before budgets restores, clearing budgets', () async {
    final repo = await _repo(dir);
    await repo.saveBudget(Budget(id: 'b', amount: 500));
    await repo.restoreAll({
      'accounts': [],
      'categories': [],
      'transactions': [],
      'recurring': [],
    });
    expect(repo.budgets, isEmpty);
  });

  test('deleting a category deletes its budget', () async {
    final repo = await _repo(dir);
    final id = repo.categories.first.id;
    await repo.saveBudget(Budget(id: 'b', categoryId: id, amount: 500));
    expect(await repo.deleteCategory(id), isTrue);
    expect(repo.budgets, isEmpty);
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
    await from.saveBudget(Budget(id: 'b', note: 'tea', amount: 500));
    final file = await BackupService.build(from, 'password1');

    final dir2 = Directory.systemTemp.createTempSync('sw_test2');
    addTearDown(() => dir2.deleteSync(recursive: true));
    final to = await _repo(dir2);
    await BackupService.restore(to, file, 'password1');
    expect((await to.allTx()).single.receipt, name);
    expect(to.budgets.single.note, 'tea');
    expect(await to.readReceipt(name), [1, 2, 3]);
  });
}
