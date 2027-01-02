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

/// What version 6 added, taken away again.
Future<void> _dropGullak(Database db) async {
  await db.execute('ALTER TABLE budgets DROP COLUMN feeds');
  await db.execute('ALTER TABLE budgets DROP COLUMN goal_id');
  await db.execute('DROP TABLE budget_months');
  await db.execute('DROP TABLE goals');
  await db.execute('DROP TABLE gullak_done');
  await db.execute('DROP TABLE goal_sources');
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
    for (final t in [
      'budgets',
      'budget_months',
      'goals',
      'gullak_done',
      'goal_sources',
    ]) {
      await db.execute('DROP TABLE $t');
    }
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
    await _dropGullak(db);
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

  Tx spend(Repo repo, String id, DateTime date, int amount) => Tx(
    id: id,
    type: TxType.expense,
    amount: amount,
    accountId: repo.accounts.first.id,
    date: date,
  );

  test('upgrading a version 5 database keeps budgets, not feeding', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await Repo.createSchema(db);
    await _dropGullak(db);
    await db.insert('budgets', {'id': 'b', 'amount': 500});
    await Repo.upgradeSchema(db, 5, Repo.schemaVersion);
    final repo = Repo.withDb(db, dir, List.filled(32, 7));
    await repo.reload();
    expect(repo.budgets.single.feeds, isFalse);
    expect(repo.goals, isEmpty);
  });

  test('upgrading a version 6 database adds the goal link', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await Repo.createSchema(db);
    await db.execute('ALTER TABLE budgets DROP COLUMN goal_id');
    await db.execute('DROP TABLE gullak_done');
    await db.execute('DROP TABLE goal_sources');
    await db.insert('budgets', {'id': 'b', 'amount': 500, 'feeds': 1});
    await Repo.upgradeSchema(db, 6, Repo.schemaVersion);
    final repo = Repo.withDb(db, dir, List.filled(32, 7));
    await repo.reload();
    expect(repo.budgets.single.goalId, isNull);
    expect(repo.budgets.single.feeds, isTrue);
  });

  test('the goal link survives a backup; older backups have none', () async {
    final repo = await _repo(dir);
    await repo.saveBudget(
      Budget(id: 'b', amount: 500, feeds: true, goalId: 'g'),
    );
    final data = await repo.dumpAll();
    await repo.restoreAll(data);
    expect(repo.budgets.single.goalId, 'g');
    await repo.restoreAll({
      ...data,
      'budgets': [
        {'id': 'b', 'amount': 500, 'feeds': 1},
      ],
    });
    expect(repo.budgets.single.goalId, isNull);
  });

  test('upgrading a version 8 database adds goal sources', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await Repo.createSchema(db);
    await db.execute('DROP TABLE goal_sources');
    await Repo.upgradeSchema(db, 8, Repo.schemaVersion);
    final repo = Repo.withDb(db, dir, List.filled(32, 7));
    await repo.reload();
    expect(repo.goalSources, isEmpty);
  });

  test('goal sources: take out, backup, delete', () async {
    final repo = await _repo(dir);
    await repo.saveBudget(Budget(id: 'linked', amount: 500, goalId: 'g'));
    await repo.saveGoal(Goal(id: 'g', name: 'Bike', target: 1000, color: 1));
    await repo.depositGoals([
      (goalId: 'g', budgetId: 'linked', amount: 300),
      (goalId: 'g', budgetId: 'other', amount: 200),
    ]);
    Map<String, int> sources() => {
      for (final s in repo.goalSources) s.budgetId: s.amount,
    };
    await repo.takeFromGoal('g', 250);
    expect(repo.goals.single.saved, 250);
    // the budget that is not linked gets its money back first
    expect(sources(), {'linked': 250, 'other': 0});

    final data = await repo.dumpAll();
    await repo.restoreAll(data);
    expect(sources(), {'linked': 250, 'other': 0});
    await repo.restoreAll({...data}..remove('goal_sources'));
    expect(repo.goalSources, isEmpty);
    await repo.restoreAll(data);
    await repo.deleteGoal('g');
    expect(repo.goalSources, isEmpty);
  });

  test('relinking a budget keeps old goal money on its line', () async {
    final repo = await _repo(dir);
    final last = DateTime(2027, 1, 10);
    Budget tea(String goal) =>
        Budget(id: 'tea', amount: 500, feeds: true, goalId: goal);
    await repo.saveBudget(tea('old'), last);
    await repo.saveGoal(
      Goal(id: 'old', name: 'Bike', target: 1000, saved: 300, color: 1),
    );
    await repo.saveBudget(tea('new'), DateTime(2027, 2, 1));
    expect(repo.goalSources, [(goalId: 'old', budgetId: 'tea', amount: 300)]);
    // saving again without a change of link writes nothing more
    await repo.saveBudget(tea('new'), DateTime(2027, 2, 2));
    expect(repo.goalSources.single.amount, 300);
  });

  test('the handled month travels in a backup', () async {
    final repo = await _repo(dir);
    await repo.saveGoal(Goal(id: 'g', name: 'Bike', target: 1000, color: 1));
    await repo.depositGoals([
      (goalId: 'g', budgetId: 'b', amount: 100),
    ], done: '2026-12');
    final data = await repo.dumpAll();
    await repo.restoreAll(data);
    expect(repo.gullakDone, '2026-12');
    await repo.restoreAll({...data}..remove('gullak_done'));
    expect(repo.gullakDone, isNull);
  });

  test('months before an update are estimates, gaps are filled', () async {
    final repo = await _repo(dir);
    await repo.saveTx(spend(repo, 't', DateTime(2026, 11, 5), 100));
    await repo.db.insert('budgets', {'id': 'b', 'amount': 500});
    await repo.ensureMonths(DateTime(2027, 1, 2));
    await repo.ensureMonths(DateTime(2027, 1, 3));
    expect(
      {for (final m in repo.budgetMonths) m.month: m.estimated},
      {'2026-11': true, '2026-12': true, '2027-01': false},
    );
    await repo.ensureMonths(DateTime(2027, 4, 1));
    expect(repo.budgetMonths.length, 6);
    expect(repo.budgetMonths.where((m) => m.estimated).length, 2);
  });

  test('estimates go back 12 months at most', () async {
    final repo = await _repo(dir);
    await repo.saveTx(spend(repo, 't', DateTime(2000, 1, 5), 100));
    await repo.db.insert('budgets', {'id': 'b', 'amount': 500});
    await repo.ensureMonths(DateTime(2027, 1, 2));
    expect(repo.budgetMonths.length, 13);
    expect(repo.budgetMonths.map((m) => m.month), contains('2026-01'));
  });

  test('deleting a category keeps its past months', () async {
    final repo = await _repo(dir);
    final id = repo.categories.first.id;
    final now = DateTime.now();
    final last = DateTime(now.year, now.month - 1);
    await repo.saveBudget(Budget(id: 'b', categoryId: id, amount: 500), last);
    expect(await repo.deleteCategory(id), isTrue);
    expect(repo.budgets, isEmpty);
    expect(repo.budgetMonths.single.month, monthKey(last));
  });

  test('counting an estimated month takes the budgets\' switches', () async {
    final repo = await _repo(dir);
    await repo.saveTx(spend(repo, 't', DateTime(2026, 12, 5), 100));
    await repo.db.insert('budgets', {'id': 'on', 'amount': 500, 'feeds': 1});
    await repo.db.insert('budgets', {'id': 'off', 'amount': 500, 'note': 'x'});
    await repo.ensureMonths(DateTime(2027, 1, 2));
    await repo.countMonth('2026-12');
    expect(
      {
        for (final m in repo.budgetMonths)
          if (m.month == '2026-12') m.budgetId: (m.estimated, m.feeds),
      },
      {'on': (false, true), 'off': (false, false)},
    );
  });

  test('a new limit leaves the past month as it was', () async {
    final repo = await _repo(dir);
    final b = Budget(id: 'b', amount: 500, feeds: true);
    await repo.saveBudget(b, DateTime(2027, 1, 10));
    await repo.saveBudget(
      Budget(id: 'b', amount: 900, feeds: true),
      DateTime(2027, 2, 1),
    );
    expect(
      {for (final m in repo.budgetMonths) m.month: m.amount},
      {'2027-01': 500, '2027-02': 900},
    );
  });

  test('deleting a budget keeps its past months', () async {
    final repo = await _repo(dir);
    final now = DateTime.now();
    await repo.saveBudget(
      Budget(id: 'b', amount: 500),
      DateTime(now.year, now.month - 1),
    );
    await repo.deleteBudget('b');
    expect(repo.budgetMonths.single.month, isNot(monthKey(now)));
  });

  test('goals: deposits add up, a broken one cannot be deleted', () async {
    final repo = await _repo(dir);
    final goal = Goal(id: 'g', name: 'Bike', target: 1000, color: 1);
    await repo.saveGoal(goal);
    await repo.depositGoals([(goalId: 'g', budgetId: 'b', amount: 300)]);
    await repo.takeFromGoal('g', 100);
    expect(repo.goals.single.saved, 200);
    await repo.saveGoal(repo.goals.single..brokenAt = DateTime(2027));
    await repo.deleteGoal('g');
    expect(repo.goals.single.saved, 200);

    final dir2 = Directory.systemTemp.createTempSync('sw_test2');
    addTearDown(() => dir2.deleteSync(recursive: true));
    await repo.saveBudget(Budget(id: 'b', amount: 500, feeds: true));
    final to = await _repo(dir2);
    await to.restoreAll(Map<String, dynamic>.from(await repo.dumpAll()));
    expect(to.goals.single.saved, 200);
    expect(to.budgets.single.feeds, isTrue);
    expect(to.budgetMonths.single.feeds, isTrue);

    await to.restoreAll({
      'accounts': [],
      'categories': [],
      'transactions': [],
      'recurring': [],
    });
    expect(to.goals, isEmpty);
    expect(to.budgetMonths, isEmpty);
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
