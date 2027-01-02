import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'budget.dart';
import 'crypto.dart';
import 'models.dart';
import 'search.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

class Repo extends ChangeNotifier {
  late final Database db;
  late final List<int> _fileKey;
  late final Directory _receiptDir;

  List<Account> accounts = [];
  List<Category> categories = [];
  List<Recurring> recurring = [];
  List<Budget> budgets = [];
  List<BudgetMonth> budgetMonths = [];
  List<Goal> goals = [];
  List<GoalSource> goalSources = [];
  String? gullakDone; // the month whose e-Gullak card was dealt with
  bool hasData = false; // any transaction ever recorded
  int version = 0; // bumped on every change so screens can refresh

  @override
  void notifyListeners() {
    version++;
    super.notifyListeners();
  }

  Repo();

  /// A Repo on a ready database (tests: plain SQLite, no key store).
  Repo.withDb(this.db, Directory receipts, List<int> fileKey)
    : _receiptDir = receipts,
      _fileKey = fileKey;

  static Future<Repo> open() async {
    final r = Repo();
    final dir = await getApplicationDocumentsDirectory();
    r._receiptDir = Directory(p.join(dir.path, 'receipts'));
    await r._receiptDir.create(recursive: true);
    final dbPath = p.join(dir.path, 'silentwallet.db');
    final fresh = !await File(dbPath).exists();
    r._fileKey = await KeyStore.fileKey(create: fresh);
    final dbKey = await KeyStore.dbKey(create: fresh);
    r.db = await openDatabase(
      dbPath,
      password: dbKey, // SQLCipher: whole database file is AES-256 encrypted
      version: schemaVersion,
      onUpgrade: upgradeSchema,
      onCreate: (db, v) => createSchema(db),
    );
    await r.reload();
    await r.ensureMonths();
    return r;
  }

  static const schemaVersion = 9;

  static const _budgetsTable = '''CREATE TABLE budgets(
      id TEXT PRIMARY KEY, category_id TEXT, note TEXT,
      amount INTEGER NOT NULL, alerted TEXT,
      feeds INTEGER NOT NULL DEFAULT 0, goal_id TEXT)''';

  static const _monthsTable = '''CREATE TABLE budget_months(
      budget_id TEXT NOT NULL, month TEXT NOT NULL, category_id TEXT,
      note TEXT, name TEXT NOT NULL, amount INTEGER NOT NULL,
      feeds INTEGER NOT NULL DEFAULT 0, estimated INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY(budget_id, month))''';

  static const _goalsTable = '''CREATE TABLE goals(
      id TEXT PRIMARY KEY, name TEXT NOT NULL, target INTEGER NOT NULL,
      saved INTEGER NOT NULL DEFAULT 0, target_date INTEGER, icon TEXT NOT NULL,
      color INTEGER NOT NULL, broken_at INTEGER)''';

  static const _doneTable = 'CREATE TABLE gullak_done(month TEXT PRIMARY KEY)';

  static const _sourcesTable = '''CREATE TABLE goal_sources(
      goal_id TEXT NOT NULL, budget_id TEXT NOT NULL, amount INTEGER NOT NULL,
      PRIMARY KEY(goal_id, budget_id))''';

  /// Brings an older database up to [schemaVersion].
  static Future<void> upgradeSchema(Database db, int from, int to) async {
    if (from < 2) {
      await db.execute(
        'ALTER TABLE accounts ADD COLUMN is_default INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (from < 3) {
      await db.execute('ALTER TABLE transactions ADD COLUMN comment TEXT');
    }
    if (from < 4) await db.execute(_budgetsTable);
    if (from < 5) {
      await db.execute(
        'ALTER TABLE recurring ADD COLUMN on_first INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (from < 6) {
      // before version 4 the budgets table was just made, with this column
      if (from >= 4) {
        await db.execute(
          'ALTER TABLE budgets ADD COLUMN feeds INTEGER NOT NULL DEFAULT 0',
        );
      }
      await db.execute(_monthsTable);
      await db.execute(_goalsTable);
    }
    if (from < 7 && from >= 4) {
      await db.execute('ALTER TABLE budgets ADD COLUMN goal_id TEXT');
    }
    if (from < 8) await db.execute(_doneTable);
    if (from < 9) await db.execute(_sourcesTable);
  }

  /// The tables and the starting accounts and categories of a new database.
  static Future<void> createSchema(Database db) async {
    await db.execute('''CREATE TABLE accounts(
      id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL,
      opening_balance INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0,
      is_default INTEGER NOT NULL DEFAULT 0)''');
    await db.execute(
      '''CREATE TABLE categories(
      id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL,
      color INTEGER NOT NULL, kind TEXT NOT NULL, is_custom INTEGER NOT NULL DEFAULT 0)''',
    );
    await db.execute('''CREATE TABLE transactions(
      id TEXT PRIMARY KEY, type TEXT NOT NULL, amount INTEGER NOT NULL,
      account_id TEXT NOT NULL, to_account_id TEXT, category_id TEXT,
      note TEXT, date INTEGER NOT NULL, receipt TEXT, recurring_id TEXT,
      comment TEXT)''');
    await db.execute('CREATE INDEX idx_tx_date ON transactions(date)');
    await db.execute('''CREATE TABLE recurring(
      id TEXT PRIMARY KEY, title TEXT NOT NULL, type TEXT NOT NULL,
      amount INTEGER NOT NULL, account_id TEXT NOT NULL, category_id TEXT,
      frequency TEXT NOT NULL, next_due INTEGER NOT NULL,
      anchor_day INTEGER NOT NULL, end_date INTEGER, active INTEGER NOT NULL DEFAULT 1,
      on_first INTEGER NOT NULL DEFAULT 0)''');
    await db.execute(_budgetsTable);
    await db.execute(_monthsTable);
    await db.execute(_goalsTable);
    await db.execute(_doneTable);
    await db.execute(_sourcesTable);
    await _seed(db);
  }

  static Future<void> _seed(Database db) async {
    final b = db.batch();
    b.insert(
      'accounts',
      Account(id: newId(), name: 'Cash', type: 'Cash', isDefault: true).toMap(),
    );
    const exp = [
      ('Food & Dining', 'restaurant'),
      ('Groceries', 'cart'),
      ('Shopping', 'bag'),
      ('Transport', 'transport'),
      ('Fuel', 'fuel'),
      ('Rent & Home', 'home'),
      ('Bills & Utilities', 'bolt'),
      ('Mobile & Internet', 'phone'),
      ('Health', 'health'),
      ('Education', 'school'),
      ('Entertainment', 'movie'),
      ('Travel', 'flight'),
      ('Gifts', 'gift'),
      ('Other', 'other'),
    ];
    for (var i = 0; i < exp.length; i++) {
      b.insert(
        'categories',
        Category(
          id: newId(),
          name: exp[i].$1,
          icon: exp[i].$2,
          color: categoryColors[i % categoryColors.length],
          kind: TxType.expense,
        ).toMap(),
      );
    }
    const inc = [
      ('Salary', 'salary'),
      ('Business', 'business'),
      ('Interest', 'savings'),
      ('Gifts', 'gift'),
      ('Other', 'other'),
    ];
    for (var i = 0; i < inc.length; i++) {
      b.insert(
        'categories',
        Category(
          id: newId(),
          name: inc[i].$1,
          icon: inc[i].$2,
          color: categoryColors[(i * 2 + 7) % categoryColors.length],
          kind: TxType.income,
        ).toMap(),
      );
    }
    await b.commit(noResult: true);
  }

  Future<void> reload() async {
    accounts = (await db.query(
      'accounts',
      orderBy: 'name COLLATE NOCASE',
    )).map(Account.fromMap).toList();
    categories = (await db.query(
      'categories',
      orderBy: 'name COLLATE NOCASE',
    )).map(Category.fromMap).toList();
    recurring = (await db.query(
      'recurring',
      orderBy: 'next_due',
    )).map(Recurring.fromMap).toList();
    budgets = (await db.query('budgets')).map(Budget.fromMap).toList();
    budgetMonths = (await db.query('budget_months'))
        .map(BudgetMonth.fromMap)
        .toList();
    goals = (await db.query(
      'goals',
      orderBy: 'name COLLATE NOCASE',
    )).map(Goal.fromMap).toList();
    goalSources = (await db.query('goal_sources')).map(_source).toList();
    gullakDone =
        (await db.rawQuery('SELECT MAX(month) AS m FROM gullak_done'))
                .first['m']
            as String?;
    hasData =
        (Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM transactions'),
            ) ??
            0) >
        0;
    notifyListeners();
  }

  Account? account(String? id) {
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  Category? category(String? id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  // ---------- Accounts ----------
  Future<void> saveAccount(Account a) async {
    // An archived account can't be the default.
    if (a.archived) a.isDefault = false;
    await db.transaction((txn) async {
      if (a.isDefault) {
        // only one default at a time
        await txn.update(
          'accounts',
          {'is_default': 0},
          where: 'id != ?',
          whereArgs: [a.id],
        );
      }
      await txn.insert(
        'accounts',
        a.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await reload();
  }

  /// Whether entries or rules still point at the account.
  Future<bool> accountInUse(String id) async {
    final used =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM transactions WHERE account_id=? OR to_account_id=?',
            [id, id],
          ),
        ) ??
        0;
    final rec =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM recurring WHERE account_id=?',
            [id],
          ),
        ) ??
        0;
    return used > 0 || rec > 0;
  }

  /// False, and nothing deleted, if the account is in use.
  Future<bool> deleteAccount(String id) async {
    if (await accountInUse(id)) return false;
    await db.delete('accounts', where: 'id=?', whereArgs: [id]);
    await reload();
    return true;
  }

  // ---------- Categories ----------
  Future<void> saveCategory(Category c) async {
    await db.insert(
      'categories',
      c.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await reload();
  }

  Future<bool> deleteCategory(String id) async {
    final used =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM transactions WHERE category_id=?',
            [id],
          ),
        ) ??
        0;
    final rec =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM recurring WHERE category_id=?',
            [id],
          ),
        ) ??
        0;
    if (used > 0 || rec > 0) return false;
    await ensureMonths();
    await db.transaction((txn) async {
      for (final row in await txn.query(
        'budgets',
        where: 'category_id=?',
        whereArgs: [id],
      )) {
        await _keepSources(txn, row['id'] as String, null, DateTime.now());
        await _dropFromNow(txn, row['id'] as String);
      }
      await txn.delete('budgets', where: 'category_id=?', whereArgs: [id]);
      await txn.delete('categories', where: 'id=?', whereArgs: [id]);
    });
    await reload();
    return true;
  }

  /// The "Other" category for [kind]; created if it was deleted or renamed.
  Future<String> otherCategoryId(TxType kind) async {
    final existing = findOtherCategoryId(categories, kind);
    if (existing != null) return existing;
    final c = Category(
      id: newId(),
      name: 'Other',
      icon: 'other',
      color: 0xFF90A4AE,
      kind: kind,
    );
    await saveCategory(c);
    return c.id;
  }

  // ---------- Transactions ----------
  Future<void> saveTx(Tx t) async {
    await db.insert(
      'transactions',
      t.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    hasData = true;
    notifyListeners();
  }

  Future<void> deleteTx(Tx t) async {
    await db.delete('transactions', where: 'id=?', whereArgs: [t.id]);
    notifyListeners();
    if (t.receipt != null) {
      try {
        await deleteReceipt(t.receipt!);
      } catch (_) {
        // the entry is deleted; only its photo file stays behind
      }
    }
  }

  Future<List<Tx>> txBetween(
    DateTime from,
    DateTime to, {
    String? accountId,
    String? categoryId,
    String? search,
  }) async {
    final where = <String>['date >= ? AND date < ?'];
    final args = <Object?>[
      from.millisecondsSinceEpoch,
      to.millisecondsSinceEpoch,
    ];
    if (accountId != null) {
      where.add('(account_id = ? OR to_account_id = ?)');
      args
        ..add(accountId)
        ..add(accountId);
    }
    if (categoryId != null) {
      where.add('category_id = ?');
      args.add(categoryId);
    }
    if (search != null && search.trim().isNotEmpty) {
      where.add('(note LIKE ? OR comment LIKE ?)');
      args
        ..add('%${search.trim()}%')
        ..add('%${search.trim()}%');
    }
    final rows = await db.query(
      'transactions',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'date DESC, rowid DESC',
    );
    return rows.map(Tx.fromMap).toList();
  }

  /// Search across ALL dates: note, category, account name or amount.
  Future<List<Tx>> search(String query, {SearchFilters? filters}) async {
    final out = <Tx>[];
    for (final t in await allTx()) {
      if (filters != null && !filters.matches(t)) continue;
      if (txMatches(
        t,
        query,
        accountName: account(t.accountId)?.name,
        toAccountName: account(t.toAccountId)?.name,
        categoryName: category(t.categoryId)?.name,
      )) {
        out.add(t);
      }
    }
    return out;
  }

  /// Every distinct note used so far (for suggestions).
  Future<List<NoteEntry>> noteHistory() async {
    final rows = await db.query(
      'transactions',
      columns: ['note', 'category_id', 'date'],
      where: "note IS NOT NULL AND TRIM(note) != ''",
    );
    return buildNoteHistory(
      rows.map(
        (r) => (
          note: r['note'] as String,
          categoryId: r['category_id'] as String?,
          date: DateTime.fromMillisecondsSinceEpoch((r['date'] as num).toInt()),
        ),
      ),
    );
  }

  /// True if [day] has at least one entry the user added (entries created
  /// automatically by recurring rules don't count).
  Future<bool> hasManualEntryOn(DateTime day) async {
    final from = DateTime(day.year, day.month, day.day);
    final to = DateTime(day.year, day.month, day.day + 1);
    final n = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM transactions '
        'WHERE date >= ? AND date < ? AND recurring_id IS NULL',
        [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
      ),
    );
    return (n ?? 0) > 0;
  }

  Future<List<Tx>> allTx() async => (await db.query(
    'transactions',
    orderBy: 'date DESC',
  )).map(Tx.fromMap).toList();

  /// Balance per account (paise) = opening + income - expense +/- transfers.
  Future<Map<String, int>> balances() async {
    final bal = {for (final a in accounts) a.id: a.openingBalance};
    // the database adds up: no row of history crosses into Dart
    for (final r in await db.rawQuery(
      'SELECT account_id AS id, SUM(CASE type WHEN \'income\' THEN amount '
      'WHEN \'expense\' THEN -amount WHEN \'transfer\' THEN -amount '
      'ELSE 0 END) AS sum FROM transactions GROUP BY account_id',
    )) {
      final id = r['id'] as String;
      bal[id] = (bal[id] ?? 0) + (r['sum'] as num).toInt();
    }
    for (final r in await db.rawQuery(
      'SELECT to_account_id AS id, SUM(amount) AS sum FROM transactions '
      'WHERE type = \'transfer\' AND to_account_id IS NOT NULL '
      'GROUP BY to_account_id',
    )) {
      final id = r['id'] as String;
      bal[id] = (bal[id] ?? 0) + (r['sum'] as num).toInt();
    }
    return bal;
  }

  // ---------- Recurring ----------
  Future<void> saveRecurring(Recurring r) async {
    await db.insert(
      'recurring',
      r.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await reload();
  }

  Future<void> deleteRecurring(String id) async {
    await db.delete('recurring', where: 'id=?', whereArgs: [id]);
    await reload();
  }

  /// Creates every missed occurrence up to today. Returns how many were added.
  Future<int> processRecurring() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var created = 0;
    // Rules with no category file their transactions under "Other".
    final other = <TxType, String>{};
    for (final k in {
      for (final r in recurring)
        if (r.active && r.categoryId == null && r.isDue(today)) r.type,
    }) {
      other[k] = await otherCategoryId(k); // may reload() the rule list
    }
    // One transaction: entries and the rule's new date are saved together, so a
    // killed app cannot post them twice. Rules are read inside it, so a second
    // call running at the same time sees the advanced dates.
    var changedAny = false;
    await db.transaction((txn) async {
      for (final row in await txn.query('recurring', where: 'active = 1')) {
        final r = Recurring.fromMap(row);
        var changed = false;
        var guard = 0;
        while (r.isDue(today) && guard++ < 1000) {
          if (r.endDate != null && r.nextDue.isAfter(r.endDate!)) {
            r.active = false;
            changed = true;
            break;
          }
          await txn.insert(
            'transactions',
            Tx(
              id: newId(),
              type: r.type,
              amount: r.amount,
              accountId: r.accountId,
              categoryId: r.categoryId ?? other[r.type],
              note: r.title,
              date: r.nextDue,
              recurringId: r.id,
            ).toMap(),
          );
          created++;
          r.nextDue = nextOccurrence(
            r.nextDue,
            r.frequency,
            anchorDay: r.anchorDay,
          );
          changed = true;
        }
        if (changed) {
          changedAny = true;
          await txn.insert(
            'recurring',
            r.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
    if (changedAny) await reload();
    return created;
  }

  // ---------- Budgets ----------
  Future<void> saveBudget(Budget b, [DateTime? now]) async {
    final today = now ?? DateTime.now();
    await ensureMonths(today); // before the limit of past months can change
    await db.transaction((txn) async {
      await _keepSources(txn, b.id, b.goalId, today);
      await txn.insert(
        'budgets',
        b.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _dropFromNow(txn, b.id, today);
      await txn.insert(
        'budget_months',
        _monthRow(b, today, await _categoryNames(txn)),
      );
    });
    await reload();
  }

  Future<void> deleteBudget(String id) async {
    await ensureMonths();
    await db.transaction((txn) async {
      await _keepSources(txn, id, null, DateTime.now());
      await _dropFromNow(txn, id);
      await txn.delete('budgets', where: 'id=?', whereArgs: [id]);
    });
    await reload();
  }

  /// Saves each budget's limit for every month up to this one. A budget with no
  /// month yet (from an update or an older backup) is also given the months
  /// since the first entry, 12 at most, marked as estimates.
  Future<void> ensureMonths([DateTime? now]) async {
    final today = now ?? DateTime.now();
    final current = monthKey(today);
    var wrote = false;
    await db.transaction((txn) async {
      final names = await _categoryNames(txn);
      final first = Sqflite.firstIntValue(
        await txn.rawQuery('SELECT MIN(date) FROM transactions'),
      );
      for (final b in (await txn.query('budgets')).map(Budget.fromMap)) {
        final last =
            (await txn.rawQuery(
                  'SELECT MAX(month) AS m FROM budget_months WHERE budget_id=?',
                  [b.id],
                )).first['m']
                as String?;
        var month = DateTime(today.year, today.month);
        if (last != null) {
          final l = monthOf(last);
          month = DateTime(l.year, l.month + 1);
        } else if (first != null) {
          final f = DateTime.fromMillisecondsSinceEpoch(first);
          if (monthKey(f).compareTo(current) < 0) {
            // one mistyped old date must not fill History with years
            final oldest = DateTime(today.year, today.month - 12);
            month = f.isBefore(oldest) ? oldest : DateTime(f.year, f.month);
          }
        }
        while (monthKey(month).compareTo(current) <= 0) {
          await txn.insert(
            'budget_months',
            _monthRow(
              b,
              month,
              names,
              estimated: last == null && monthKey(month) != current,
            ),
          );
          wrote = true;
          month = DateTime(month.year, month.month + 1);
        }
      }
    });
    if (wrote) await reload();
  }

  /// The user confirms an estimated month's limits, so it can add money. It
  /// feeds e-Gullak as its budgets do now.
  Future<void> countMonth(String month) async {
    await db.transaction((txn) async {
      final rows = await txn.query(
        'budget_months',
        where: 'month = ?',
        whereArgs: [month],
      );
      final budgets = await txn.query('budgets');
      for (final row in counted(
        rows.map(BudgetMonth.fromMap),
        budgets.map(Budget.fromMap),
      )) {
        await txn.insert(
          'budget_months',
          row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    await reload();
  }

  static Future<Map<String, String>> _categoryNames(Transaction txn) async => {
    for (final c in await txn.query('categories'))
      c['id'] as String: c['name'] as String,
  };

  static Map<String, Object?> _monthRow(
    Budget b,
    DateTime month,
    Map<String, String> names, {
    bool estimated = false,
  }) => BudgetMonth(
    budgetId: b.id,
    month: monthKey(month),
    categoryId: b.categoryId,
    note: b.note,
    name: b.isOverall ? 'Overall' : b.note ?? names[b.categoryId] ?? 'Category',
    amount: b.amount,
    feeds: b.feeds,
    estimated: estimated,
  ).toMap();

  /// This month and any later one; past months stay.
  static Future<void> _dropFromNow(
    Transaction txn,
    String budgetId, [
    DateTime? now,
  ]) => txn.delete(
    'budget_months',
    where: 'budget_id=? AND month>=?',
    whereArgs: [budgetId, monthKey(now ?? DateTime.now())],
  );

  // ---------- e-Gullak ----------
  Future<void> saveGoal(Goal g) async {
    await db.insert(
      'goals',
      g.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await reload();
  }

  /// Its money goes back to the unsaved pot. A finished goal is spent money,
  /// so it stays.
  Future<void> deleteGoal(String id) async {
    await db.transaction((txn) async {
      final gone = await txn.delete(
        'goals',
        where: 'id=? AND broken_at IS NULL',
        whereArgs: [id],
      );
      if (gone > 0) {
        await txn.delete('goal_sources', where: 'goal_id=?', whereArgs: [id]);
      }
    });
    await reload();
  }

  Future<void> setGullakDone(String month) async {
    await db.insert('gullak_done', {
      'month': month,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await reload();
  }

  /// Puts leftover into goals, noting the budget each amount came from. [done]
  /// marks that month's card as dealt with, in the same step.
  Future<void> depositGoals(List<GoalSource> amounts, {String? done}) async {
    await db.transaction((txn) async {
      if (done != null) {
        await txn.insert('gullak_done', {
          'month': done,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final a in amounts) {
        await txn.rawUpdate('UPDATE goals SET saved = saved + ? WHERE id=?', [
          a.amount,
          a.goalId,
        ]);
        await _addSource(txn, a);
      }
    });
    await reload();
  }

  static Future<void> _addSource(Transaction txn, GoalSource a) async {
    await txn.rawInsert('INSERT OR IGNORE INTO goal_sources VALUES(?, ?, 0)', [
      a.goalId,
      a.budgetId,
    ]);
    await txn.rawUpdate(
      'UPDATE goal_sources SET amount = amount + ? '
      'WHERE goal_id=? AND budget_id=?',
      [a.amount, a.goalId, a.budgetId],
    );
  }

  /// Before budget [id] stops pointing where it did, writes down the sources
  /// that the links have been standing in for.
  static Future<void> _keepSources(
    Transaction txn,
    String id,
    String? goalId,
    DateTime today,
  ) async {
    final budgets = (await txn.query('budgets')).map(Budget.fromMap).toList();
    if (!budgets.any((b) => b.id == id && b.goalId != goalId)) return;
    final assumed = assumedSources(
      (await txn.query('budget_months')).map(BudgetMonth.fromMap),
      (await txn.query('transactions')).map(Tx.fromMap),
      (await txn.query('goals')).map(Goal.fromMap),
      budgets,
      (await txn.query('goal_sources')).map(_source),
      today,
    );
    for (final a in assumed) {
      await _addSource(txn, a);
    }
  }

  static GoalSource _source(Map<String, Object?> m) => (
    goalId: m['goal_id'] as String,
    budgetId: m['budget_id'] as String,
    amount: (m['amount'] as num).toInt(),
  );

  /// Returns money from a goal to the unsaved pot.
  Future<void> takeFromGoal(String goalId, int amount) async {
    await db.transaction((txn) async {
      await txn.rawUpdate('UPDATE goals SET saved = saved - ? WHERE id=?', [
        amount,
        goalId,
      ]);
      final goal = await txn.query('goals', where: 'id=?', whereArgs: [goalId]);
      final linked = {
        for (final b in await txn.query(
          'budgets',
          where: 'goal_id=?',
          whereArgs: [goalId],
        ))
          b['id'] as String,
      };
      final rows = await txn.query(
        'goal_sources',
        where: 'goal_id=?',
        whereArgs: [goalId],
        orderBy: 'budget_id',
      );
      for (final e in trimSources(rows, linked, goal.single['saved'] as int)) {
        await txn.update(
          'goal_sources',
          {'amount': e.amount},
          where: 'goal_id=? AND budget_id=?',
          whereArgs: [goalId, e.budgetId],
        );
      }
    });
    await reload();
  }

  /// Remembers a sent alert. No listeners are told: nothing on screen changes,
  /// and the alert service is one of them.
  Future<void> markAlerted(Budget b, String alerted) async {
    b.alerted = alerted;
    await db.update(
      'budgets',
      {'alerted': alerted},
      where: 'id=?',
      whereArgs: [b.id],
    );
  }

  // ---------- Receipts (AES-256-GCM encrypted files) ----------
  Future<String> saveReceipt(Uint8List jpg) async {
    final name = '${newId()}.enc';
    await File(p.join(_receiptDir.path, name))
        .writeAsBytes(await encryptBytes(jpg, _fileKey), flush: true);
    return name;
  }

  Future<Uint8List?> readReceipt(String name) async {
    final f = File(p.join(_receiptDir.path, name));
    if (!await f.exists()) return null;
    return decryptBytes(await f.readAsBytes(), _fileKey);
  }

  Future<void> deleteReceipt(String name) async {
    final f = File(p.join(_receiptDir.path, name));
    if (await f.exists()) await f.delete();
  }

  // ---------- Backup support ----------
  Future<Map<String, Object?>> dumpAll() async => {
    'accounts': await db.query('accounts'),
    'categories': await db.query('categories'),
    'transactions': await db.query('transactions'),
    'recurring': await db.query('recurring'),
    'budgets': await db.query('budgets'),
    'budget_months': await db.query('budget_months'),
    'goals': await db.query('goals'),
    'gullak_done': await db.query('gullak_done'),
    'goal_sources': await db.query('goal_sources'),
  };

  Future<void> restoreAll(Map<String, dynamic> data) async {
    await db.transaction((txn) async {
      const tables = ['accounts', 'categories', 'transactions', 'recurring'];
      const later = [
        'budgets',
        'budget_months',
        'goals',
        'gullak_done',
        'goal_sources',
      ];
      for (final t in [...tables, ...later]) {
        await txn.delete(t);
      }
      for (final t in [...tables, ...later]) {
        // backups made before a feature have no list for it
        final rows = later.contains(t) ? data[t] ?? const [] : data[t];
        for (final row in (rows as List)) {
          await txn.insert(t, Map<String, Object?>.from(row as Map));
        }
      }
    });
    // Remove receipt files not referenced any more.
    final keep = (await db.query(
      'transactions',
      columns: ['receipt'],
    )).map((r) => r['receipt']).whereType<String>().toSet();
    for (final f in _receiptDir.listSync().whereType<File>()) {
      if (!keep.contains(p.basename(f.path))) await f.delete();
    }
    await reload();
    await ensureMonths();
  }

  Future<void> writeReceiptRaw(String name, Uint8List jpg) async {
    await File(p.join(_receiptDir.path, name))
        .writeAsBytes(await encryptBytes(jpg, _fileKey), flush: true);
  }
}
