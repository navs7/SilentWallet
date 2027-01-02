import 'dart:io';

import 'package:flutter/services.dart';
import 'package:silentwallet/core/budget.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/core/repo.dart';
import 'package:silentwallet/core/search.dart';

/// A Repo that never touches the (native, encrypted) database. The query
/// methods read from [txs]; accounts / categories are plain public lists.
class FakeRepo extends Repo {
  List<Tx> txs;
  FakeRepo({this.txs = const []});

  bool failNext = false; // the next save or delete throws
  void _maybeFail() {
    if (!failNext) return;
    failNext = false;
    throw Exception('disk full');
  }

  @override
  Future<List<Tx>> allTx() async =>
      [...txs]..sort((a, b) => b.date.compareTo(a.date));

  @override
  Future<List<Tx>> txBetween(
    DateTime from,
    DateTime to, {
    String? accountId,
    String? categoryId,
    String? search,
  }) async => (await allTx())
      .where((t) => !t.date.isBefore(from) && t.date.isBefore(to))
      .where(
        (t) =>
            accountId == null ||
            t.accountId == accountId ||
            t.toAccountId == accountId,
      )
      .toList();

  /// How many times the all-dates search ran (typing is debounced).
  int searchCalls = 0;

  @override
  Future<List<Tx>> search(String query, {SearchFilters? filters}) {
    searchCalls++;
    return super.search(query, filters: filters);
  }

  Map<String, int> balanceMap = {};

  @override
  Future<Map<String, int>> balances() async => balanceMap;

  @override
  Future<List<NoteEntry>> noteHistory() async => buildNoteHistory(
    txs.map((t) => (note: t.note, categoryId: t.categoryId, date: t.date)),
  );

  int processCalls = 0;

  @override
  Future<int> processRecurring() async {
    processCalls++;
    return 0;
  }

  /// Transactions saved through the UI (the real Repo would write the DB).
  final saved = <Tx>[];

  @override
  Future<void> saveTx(Tx t) async {
    _maybeFail();
    saved.add(t);
    txs = [...txs.where((x) => x.id != t.id), t];
    hasData = true;
    notifyListeners();
  }

  /// Recurring rules saved through the UI.
  final savedRules = <Recurring>[];

  @override
  Future<void> saveRecurring(Recurring r) async {
    savedRules.add(r);
    recurring = [...recurring.where((x) => x.id != r.id), r];
    notifyListeners();
  }

  @override
  Future<void> deleteTx(Tx t) async {
    _maybeFail();
    txs = [...txs.where((x) => x.id != t.id)];
    notifyListeners();
  }

  @override
  Future<void> deleteRecurring(String id) async {
    recurring = [...recurring.where((x) => x.id != id)];
    notifyListeners();
  }

  @override
  Future<void> saveBudget(Budget b, [DateTime? now]) async {
    budgets = [...budgets.where((x) => x.id != b.id), b];
    notifyListeners();
  }

  @override
  Future<void> deleteBudget(String id) async {
    _maybeFail();
    budgets = budgets.where((b) => b.id != id).toList();
    notifyListeners();
  }

  @override
  Future<void> ensureMonths([DateTime? now]) async {}

  @override
  Future<void> countMonth(String month) async {
    budgetMonths = [
      ...budgetMonths.where((r) => r.month != month),
      ...counted(budgetMonths.where((r) => r.month == month), budgets),
    ];
    notifyListeners();
  }

  @override
  Future<void> saveGoal(Goal g) async {
    _maybeFail();
    goals = [...goals.where((x) => x.id != g.id), g];
    notifyListeners();
  }

  @override
  Future<void> deleteGoal(String id) async {
    _maybeFail();
    goals = goals.where((g) => g.id != id || g.brokenAt != null).toList();
    notifyListeners();
  }

  @override
  Future<void> setGullakDone(String month) async {
    gullakDone = month;
    notifyListeners();
  }

  @override
  Future<void> depositGoals(List<GoalSource> amounts, {String? done}) async {
    _maybeFail();
    gullakDone = done ?? gullakDone;
    for (final a in amounts) {
      goals.singleWhere((g) => g.id == a.goalId).saved += a.amount;
    }
    goalSources = [...goalSources, ...amounts];
    notifyListeners();
  }

  @override
  Future<void> takeFromGoal(String goalId, int amount) async {
    _maybeFail();
    goals.singleWhere((g) => g.id == goalId).saved -= amount;
    notifyListeners();
  }

  @override
  Future<void> markAlerted(Budget b, String alerted) async =>
      b.alerted = alerted;

  /// Set by tests: has the user added an entry today?
  bool manualEntryToday = false;

  @override
  Future<bool> hasManualEntryOn(DateTime day) async => manualEntryToday;

  @override
  Future<Uint8List?> readReceipt(String name) async => null;

  @override
  Future<void> saveAccount(Account a) async {
    if (a.archived) a.isDefault = false;
    accounts = [
      ...accounts.where((x) => x.id != a.id).map((x) {
        if (a.isDefault) x.isDefault = false;
        return x;
      }),
      a,
    ];
    notifyListeners();
  }

  @override
  Future<bool> accountInUse(String id) async =>
      txs.any((t) => t.accountId == id || t.toAccountId == id) ||
      recurring.any((r) => r.accountId == id);

  @override
  Future<bool> deleteAccount(String id) async {
    if (await accountInUse(id)) return false; // like the real one
    accounts = accounts.where((a) => a.id != id).toList();
    notifyListeners();
    return true;
  }

  @override
  Future<bool> deleteCategory(String id) async {
    if (txs.any((t) => t.categoryId == id) ||
        recurring.any((r) => r.categoryId == id)) {
      return false; // in use, like the real one
    }
    categories = categories.where((c) => c.id != id).toList();
    notifyListeners();
    return true;
  }

  @override
  Future<void> saveCategory(Category c) async {
    categories = [...categories.where((x) => x.id != c.id), c];
    notifyListeners();
  }
}

const defaultExpenseNames = [
  'Food & Dining',
  'Groceries',
  'Shopping',
  'Transport',
  'Fuel',
  'Rent & Home',
  'Bills & Utilities',
  'Mobile & Internet',
  'Health',
  'Education',
  'Entertainment',
  'Travel',
  'Gifts',
  'Other',
];

List<Category> sampleCategories({int extraCustom = 0}) => [
  for (var i = 0; i < defaultExpenseNames.length; i++)
    Category(
      id: 'e$i',
      name: defaultExpenseNames[i],
      icon: 'other',
      color: 0xFF64B5F6,
      kind: TxType.expense,
    ),
  for (var i = 0; i < extraCustom; i++)
    Category(
      id: 'x$i',
      name: 'Custom tag $i',
      icon: 'other',
      color: 0xFF81C784,
      kind: TxType.expense,
      isCustom: true,
    ),
  Category(
    id: 'i1',
    name: 'Salary',
    icon: 'salary',
    color: 0xFF81C784,
    kind: TxType.income,
  ),
];

List<Account> sampleAccounts() => [
  Account(id: 'a1', name: 'Cash', type: 'Cash'),
  Account(id: 'a2', name: 'HDFC Savings', type: 'Bank'),
];

Tx sampleTx(
  String id,
  DateTime date, {
  String note = '',
  int paise = 10000,
  String? categoryId,
  String accountId = 'a1',
}) => Tx(
  id: id,
  type: TxType.expense,
  amount: paise,
  accountId: accountId,
  categoryId: categoryId,
  note: note,
  date: date,
);

/// Flutter tests draw text with a placeholder font whose letters are as wide as
/// they are tall. Load the app's real font (Inter) so text sizes in tests match
/// a phone.
Future<void> loadAppFonts() async {
  final f = File('assets/fonts/Inter-Variable.ttf');
  final loader = FontLoader('Inter')
    ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  await loader.load();
}
