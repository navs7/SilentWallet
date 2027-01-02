import 'dart:math';

import 'models.dart';

// Monthly budget sums. Every function takes entries the caller already read.

/// True if [t] counts against [b]. Only expenses count.
bool budgetCovers(Budget b, Tx t) {
  if (t.type != TxType.expense) return false;
  if (b.categoryId != null) return t.categoryId == b.categoryId;
  final word = b.note?.trim().toLowerCase();
  return word == null || t.note.toLowerCase().contains(word);
}

int spentOn(Budget b, Iterable<Tx> txs, {String? excludeId}) => txs
    .where((t) => t.id != excludeId && budgetCovers(b, t))
    .fold(0, (sum, t) => sum + t.amount);

/// 0 below 80% of the limit, 80 from there, 100 once the limit is reached.
int budgetLevel(int spent, int limit) => spent >= limit
    ? 100
    : spent * 5 >= limit * 4
    ? 80
    : 0;

/// What [Budget.alerted] holds after telling the user about [level].
String alertKey(DateTime month, int level) =>
    '${month.year}-${month.month}:$level';

/// What is left, spread over the days left in [today]'s month (today included).
int safePerDay(int limit, int spent, DateTime today) {
  final days = DateTime(today.year, today.month + 1, 0).day - today.day + 1;
  return spent >= limit ? 0 : (limit - spent) ~/ days;
}

/// Average monthly spend over the last 3 full months (fewer if the history is
/// shorter), rounded up to ₹100. Null when there is nothing to go on.
int? suggestLimit(Budget target, List<Tx> all, DateTime today) {
  if (all.isEmpty) return null;
  final first = all.map((t) => t.date).reduce((a, b) => a.isBefore(b) ? a : b);
  final end = DateTime(today.year, today.month);
  var start = DateTime(today.year, today.month - 3);
  final firstMonth = DateTime(first.year, first.month);
  if (firstMonth.isAfter(start)) start = firstMonth;
  final months = (end.year - start.year) * 12 + end.month - start.month;
  if (months <= 0) return null;
  final spent = spentOn(
    target,
    all.where((t) => !t.date.isBefore(start) && t.date.isBefore(end)),
  );
  if (spent == 0) return null;
  const hundred = 10000; // paise
  return (spent / months / hundred).ceil() * hundred;
}

// ---------- History and e-Gullak ----------

/// What one month leaves for e-Gullak. [rows] and [txs] are that month's.
/// An overall budget caps it: a category inside it cannot save money that the
/// month as a whole did not.
int monthLeftover(Iterable<BudgetMonth> rows, Iterable<Tx> txs) {
  var sum = 0;
  int? cap;
  for (final r in rows) {
    final budget = r.budget;
    final left = max(0, r.amount - spentOn(budget, txs));
    if (r.feeds) sum += left;
    if (budget.isOverall) cap = left;
  }
  return cap == null ? sum : min(sum, cap);
}

/// Narrower budgets before the overall one, in a fixed order: the database
/// gives rows in no particular order.
List<BudgetMonth> _narrowFirst(Iterable<BudgetMonth> rows) => rows.toList()
  ..sort((a, b) {
    final overall = (a.budget.isOverall ? 1 : 0) - (b.budget.isOverall ? 1 : 0);
    return overall != 0 ? overall : a.budgetId.compareTo(b.budgetId);
  });

/// [monthLeftover] split between the budgets it came from.
Map<String, int> _monthShares(Iterable<BudgetMonth> rows, Iterable<Tx> txs) {
  var left = monthLeftover(rows, txs);
  final shares = <String, int>{};
  for (final r in _narrowFirst(rows)) {
    if (!r.feeds) continue;
    final share = min(left, max(0, r.amount - spentOn(r.budget, txs)));
    if (share > 0) shares[r.budgetId] = share;
    left -= share;
  }
  return shares;
}

/// What each budget left over in all, less the recorded [sources], and where
/// money saved without a source belongs: on the goal's linked budgets.
/// [placed] is that assumption; [rest] is what no link accounts for.
({Map<String, int> left, List<GoalSource> placed, int rest}) _place(
  Iterable<BudgetMonth> rows,
  Iterable<Tx> txs,
  Iterable<Goal> goals,
  Iterable<Budget> budgets,
  Iterable<GoalSource> sources,
  DateTime today,
) {
  final months = _endedMonths(rows, today);
  final spent = _byMonth(txs);
  final left = <String, int>{};
  for (final month in months.keys.toList()..sort()) {
    final shares = _monthShares(months[month]!, spent[month] ?? const []);
    for (final e in shares.entries) {
      left[e.key] = (left[e.key] ?? 0) + e.value;
    }
  }
  final recorded = <String, int>{};
  for (final s in sources) {
    left[s.budgetId] = (left[s.budgetId] ?? 0) - s.amount;
    recorded[s.goalId] = (recorded[s.goalId] ?? 0) + s.amount;
  }
  final placed = <GoalSource>[];
  var rest = 0;
  for (final g in goals) {
    var unrecorded = max(0, g.saved - (recorded[g.id] ?? 0));
    for (final b in budgets) {
      if (b.goalId != g.id) continue;
      final amount = max(0, min(unrecorded, left[b.id] ?? 0));
      if (amount == 0) continue;
      placed.add((goalId: g.id, budgetId: b.id, amount: amount));
      left[b.id] = left[b.id]! - amount;
      unrecorded -= amount;
    }
    rest += unrecorded;
  }
  return (left: left, placed: placed, rest: rest);
}

/// The sources to write down before a budget's link changes, so money already
/// saved does not move to another budget's line.
List<GoalSource> assumedSources(
  Iterable<BudgetMonth> rows,
  Iterable<Tx> txs,
  Iterable<Goal> goals,
  Iterable<Budget> budgets,
  Iterable<GoalSource> sources,
  DateTime today,
) => _place(rows, txs, goals, budgets, sources, today).placed;

/// [unsavedPot] by budget; the amounts add up to it exactly.
Map<String, int> unsavedByBudget(
  Iterable<BudgetMonth> rows,
  Iterable<Tx> txs,
  Iterable<Goal> goals,
  Iterable<Budget> budgets,
  Iterable<GoalSource> sources,
  DateTime today,
) {
  final placing = _place(rows, txs, goals, budgets, sources, today);
  final left = placing.left;
  var rest = placing.rest;
  for (final id in left.keys.toList()) {
    final taken = max(0, min(rest, left[id]!));
    left[id] = left[id]! - taken;
    rest -= taken;
  }
  // a late entry can leave less than was taken: trim to what the pot says
  var pot = unsavedPot(leftovers(rows, txs, today), goals);
  final result = <String, int>{};
  for (final e in left.entries) {
    final amount = max(0, min(pot, e.value));
    if (amount > 0) result[e.key] = amount;
    pot -= amount;
  }
  return result;
}

/// Splits [amounts] (by goal) over the budgets with unsaved money, each goal
/// drawing on its linked budget first.
List<GoalSource> drawFrom(
  Map<String, int> amounts,
  Map<String, int> unsaved,
  Iterable<Budget> budgets,
) {
  final left = {...unsaved};
  final links = {for (final b in budgets) b.id: b.goalId};
  final need = {...amounts};
  final sources = <GoalSource>[];
  void draw(String goalId, bool linked) {
    for (final id in left.keys.toList()) {
      if ((links[id] == goalId) != linked) continue;
      final amount = min(need[goalId]!, left[id]!);
      if (amount <= 0) continue;
      sources.add((goalId: goalId, budgetId: id, amount: amount));
      left[id] = left[id]! - amount;
      need[goalId] = need[goalId]! - amount;
    }
  }

  // every goal takes from its own link before anyone takes the rest
  for (final linked in [true, false]) {
    for (final id in amounts.keys) {
      draw(id, linked);
    }
  }
  return sources;
}

/// New amounts for one goal's source [rows] so they add up to no more than
/// [saved]. Money goes back to the budgets not [linked] to the goal first.
List<({String budgetId, int amount})> trimSources(
  List<Map<String, Object?>> rows,
  Set<String> linked,
  int saved,
) {
  var over = -max(0, saved);
  for (final r in rows) {
    over += r['amount'] as int;
  }
  final changed = <({String budgetId, int amount})>[];
  for (final isLinked in [false, true]) {
    for (final r in rows) {
      final id = r['budget_id'] as String;
      final amount = r['amount'] as int;
      if (over <= 0 || amount <= 0 || linked.contains(id) != isLinked) continue;
      final cut = min(over, amount);
      changed.add((budgetId: id, amount: amount - cut));
      over -= cut;
    }
  }
  return changed;
}

/// [rows] once the user counts their month: estimates become real, feeding
/// e-Gullak as their [budgets] do now. A saved month also takes in the budgets
/// switched on since, and never loses one. The preview and the save use this.
List<BudgetMonth> counted(
  Iterable<BudgetMonth> rows,
  Iterable<Budget> budgets,
) {
  final feeding = {
    for (final b in budgets)
      if (b.feeds) b.id,
  };
  return [
    for (final r in rows)
      BudgetMonth.fromMap({
        ...r.toMap(),
        'estimated': 0,
        'feeds': (!r.estimated && r.feeds) || feeding.contains(r.budgetId)
            ? 1
            : 0,
      }),
  ];
}

/// Rows of ended months with saved (not estimated) limits.
Map<String, List<BudgetMonth>> _endedMonths(
  Iterable<BudgetMonth> rows,
  DateTime today,
) {
  final current = monthKey(today);
  final byMonth = <String, List<BudgetMonth>>{};
  for (final r in rows) {
    if (!r.estimated && r.month.compareTo(current) < 0) {
      (byMonth[r.month] ??= []).add(r);
    }
  }
  return byMonth;
}

Map<String, List<Tx>> _byMonth(Iterable<Tx> txs) {
  final byMonth = <String, List<Tx>>{};
  for (final t in txs) {
    (byMonth[monthKey(t.date)] ??= []).add(t);
  }
  return byMonth;
}

/// [monthLeftover] of every ended month with saved (not estimated) limits.
Map<String, int> leftovers(
  Iterable<BudgetMonth> rows,
  Iterable<Tx> txs,
  DateTime today,
) {
  final byMonth = _endedMonths(rows, today);
  final spent = _byMonth(txs);
  return {
    for (final e in byMonth.entries)
      e.key: monthLeftover(e.value, spent[e.key] ?? const []),
  };
}

/// Leftover not yet put into a goal. Money in broken goals is spent, so it
/// still counts against it. A late entry cannot push it below zero.
int unsavedPot(Map<String, int> leftovers, Iterable<Goal> goals) => max(
  0,
  leftovers.values.fold(0, (a, b) => a + b) -
      goals.fold(0, (a, g) => a + g.saved),
);

/// What month end offers to move for one month's [rows] into the goals their
/// [budgets] are linked to. [available] is the most that may move. A finished,
/// deleted or full goal gets nothing: that leftover stays in the pot.
List<({BudgetMonth row, Goal goal, int amount})> linkedMoves(
  Iterable<BudgetMonth> rows,
  Iterable<Budget> budgets,
  Iterable<Goal> goals,
  Iterable<Tx> txs,
  int available, [
  Map<String, int>? unsaved, // by budget
]) {
  final links = {for (final b in budgets) b.id: b.goalId};
  final open = {
    for (final g in goals)
      if (g.brokenAt == null) g.id: g,
  };
  final need = {for (final g in open.values) g.id: max(0, g.target - g.saved)};
  final moves = <({BudgetMonth row, Goal goal, int amount})>[];
  // overall last, so it cannot take what a narrower budget is linked for
  for (final r in _narrowFirst(rows)) {
    final goal = open[links[r.budgetId]];
    if (goal == null || !r.feeds || r.estimated) continue;
    var left = max(0, r.amount - spentOn(r.budget, txs));
    if (unsaved != null) left = min(left, unsaved[r.budgetId] ?? 0);
    final amount = min(left, min(need[goal.id]!, available));
    if (amount <= 0) continue;
    moves.add((row: r, goal: goal, amount: amount));
    need[goal.id] = need[goal.id]! - amount;
    available -= amount;
  }
  return moves;
}

/// Whole rupees to save each month to reach [g] in time; null without a date.
/// A date this month or past asks for all of it.
int? perMonthFor(Goal g, DateTime today) {
  final by = g.targetDate;
  if (by == null) return null;
  final left = max(0, g.target - g.saved);
  final months = (by.year - today.year) * 12 + by.month - today.month;
  return months <= 0 ? left : (left / months / 100).ceil() * 100;
}
