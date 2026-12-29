import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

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
    return r;
  }

  static const schemaVersion = 5;

  static const _budgetsTable = '''CREATE TABLE budgets(
      id TEXT PRIMARY KEY, category_id TEXT, note TEXT,
      amount INTEGER NOT NULL, alerted TEXT)''';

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
    await db.transaction((txn) async {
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
  Future<void> saveBudget(Budget b) async {
    await db.insert(
      'budgets',
      b.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await reload();
  }

  Future<void> deleteBudget(String id) async {
    await db.delete('budgets', where: 'id=?', whereArgs: [id]);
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
  };

  Future<void> restoreAll(Map<String, dynamic> data) async {
    await db.transaction((txn) async {
      const tables = ['accounts', 'categories', 'transactions', 'recurring'];
      for (final t in [...tables, 'budgets']) {
        await txn.delete(t);
      }
      for (final t in [...tables, 'budgets']) {
        // backups made before budgets have no such list
        final rows = t == 'budgets' ? data[t] ?? const [] : data[t];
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
  }

  Future<void> writeReceiptRaw(String name, Uint8List jpg) async {
    await File(p.join(_receiptDir.path, name))
        .writeAsBytes(await encryptBytes(jpg, _fileKey), flush: true);
  }
}
