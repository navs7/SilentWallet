import 'package:flutter/material.dart';

enum TxType { expense, income, transfer }

enum Frequency { daily, weekly, monthly, yearly }

/// Icons a user can pick for a category. Stored by index-stable key.
const categoryIcons = <String, IconData>{
  'restaurant': Icons.restaurant,
  'cart': Icons.shopping_cart,
  'bag': Icons.shopping_bag,
  'transport': Icons.directions_bus,
  'car': Icons.directions_car,
  'fuel': Icons.local_gas_station,
  'home': Icons.home,
  'bolt': Icons.bolt,
  'phone': Icons.smartphone,
  'health': Icons.local_hospital,
  'school': Icons.school,
  'movie': Icons.movie,
  'flight': Icons.flight,
  'gift': Icons.card_giftcard,
  'pets': Icons.pets,
  'fitness': Icons.fitness_center,
  'salary': Icons.payments,
  'business': Icons.business_center,
  'savings': Icons.savings,
  'bank': Icons.account_balance,
  'other': Icons.category,
};

const categoryColors = <int>[
  0xFFE57373,
  0xFFF06292,
  0xFFBA68C8,
  0xFF9575CD,
  0xFF7986CB,
  0xFF64B5F6,
  0xFF4DD0E1,
  0xFF4DB6AC,
  0xFF81C784,
  0xFFAED581,
  0xFFFFD54F,
  0xFFFFB74D,
  0xFFA1887F,
  0xFF90A4AE,
];

const accountTypes = <String, IconData>{
  'Cash': Icons.account_balance_wallet,
  'Bank': Icons.account_balance,
  'Card': Icons.credit_card,
  'UPI / Wallet': Icons.phone_android,
  'Other': Icons.folder,
};

class Account {
  final String id;
  String name;
  String type;
  int openingBalance; // paise
  bool archived;
  bool isDefault; // pre-selected when adding a transaction
  Account({
    required this.id,
    required this.name,
    required this.type,
    this.openingBalance = 0,
    this.archived = false,
    this.isDefault = false,
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'type': type,
    'opening_balance': openingBalance,
    'archived': archived ? 1 : 0,
    'is_default': isDefault ? 1 : 0,
  };

  factory Account.fromMap(Map<String, Object?> m) => Account(
    id: m['id'] as String,
    name: m['name'] as String,
    type: m['type'] as String,
    openingBalance: (m['opening_balance'] as num).toInt(),
    archived: (m['archived'] as num) == 1,
    // Missing in backups made before the default-account feature.
    isDefault: ((m['is_default'] ?? 0) as num) == 1,
  );
}

/// The built-in "Other" category (or "Others") of the given kind, if present.
/// Transactions saved without a category are filed under it.
String? findOtherCategoryId(List<Category> categories, TxType kind) {
  for (final c in categories) {
    final n = c.name.trim().toLowerCase();
    if (c.kind == kind && (n == 'other' || n == 'others')) return c.id;
  }
  return null;
}

/// The account to pre-select for a new transaction: the one marked default
/// (if it is still active), otherwise the first active account.
String? defaultAccountId(List<Account> accounts) {
  final active = accounts.where((a) => !a.archived).toList();
  for (final a in active) {
    if (a.isDefault) return a.id;
  }
  return active.isEmpty ? null : active.first.id;
}

/// Accounts for a picker: the default first, the rest in their given order.
List<Account> accountsDefaultFirst(List<Account> accounts) => [
  ...accounts.where((a) => a.isDefault && !a.archived),
  ...accounts.where((a) => !(a.isDefault && !a.archived)),
];

class Category {
  final String id;
  String name;
  String icon;
  int color;
  TxType kind; // expense or income
  bool isCustom;
  Category({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.kind,
    this.isCustom = false,
  });

  IconData get iconData => categoryIcons[icon] ?? Icons.category;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'icon': icon,
    'color': color,
    'kind': kind.name,
    'is_custom': isCustom ? 1 : 0,
  };

  factory Category.fromMap(Map<String, Object?> m) => Category(
    id: m['id'] as String,
    name: m['name'] as String,
    icon: m['icon'] as String,
    color: (m['color'] as num).toInt(),
    kind: TxType.values.byName(m['kind'] as String),
    isCustom: (m['is_custom'] as num) == 1,
  );
}

class Tx {
  final String id;
  TxType type;
  int amount; // paise, always positive
  String accountId;
  String? toAccountId; // transfers only
  String? categoryId;
  String note;
  String comment; // longer free text, separate from the short note
  DateTime date;
  String? receipt; // encrypted file name
  String? recurringId;
  Tx({
    required this.id,
    required this.type,
    required this.amount,
    required this.accountId,
    this.toAccountId,
    this.categoryId,
    this.note = '',
    this.comment = '',
    required this.date,
    this.receipt,
    this.recurringId,
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'type': type.name,
    'amount': amount,
    'account_id': accountId,
    'to_account_id': toAccountId,
    'category_id': categoryId,
    'note': note,
    'comment': comment,
    'date': date.millisecondsSinceEpoch,
    'receipt': receipt,
    'recurring_id': recurringId,
  };

  factory Tx.fromMap(Map<String, Object?> m) => Tx(
    id: m['id'] as String,
    type: TxType.values.byName(m['type'] as String),
    amount: (m['amount'] as num).toInt(),
    accountId: m['account_id'] as String,
    toAccountId: m['to_account_id'] as String?,
    categoryId: m['category_id'] as String?,
    note: (m['note'] as String?) ?? '',
    // missing in data saved before comments existed
    comment: (m['comment'] as String?) ?? '',
    date: DateTime.fromMillisecondsSinceEpoch((m['date'] as num).toInt()),
    receipt: m['receipt'] as String?,
    recurringId: m['recurring_id'] as String?,
  );
}

class Recurring {
  final String id;
  String title;
  TxType type; // expense or income
  int amount;
  String accountId;
  String? categoryId;
  Frequency frequency;
  DateTime nextDue;
  int anchorDay; // day-of-month for monthly rules
  DateTime? endDate;
  bool active;
  bool onFirst; // monthly: enter it on the 1st of the month it is due in
  Recurring({
    required this.id,
    required this.title,
    required this.type,
    required this.amount,
    required this.accountId,
    this.categoryId,
    required this.frequency,
    required this.nextDue,
    required this.anchorDay,
    this.endDate,
    this.active = true,
    this.onFirst = false,
  });

  /// Whether [nextDue]'s entry should exist by [today].
  bool isDue(DateTime today) => onFirst && frequency == Frequency.monthly
      ? nextDue.isBefore(DateTime(today.year, today.month + 1))
      : !nextDue.isAfter(today);

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'type': type.name,
    'amount': amount,
    'account_id': accountId,
    'category_id': categoryId,
    'frequency': frequency.name,
    'next_due': nextDue.millisecondsSinceEpoch,
    'anchor_day': anchorDay,
    'end_date': endDate?.millisecondsSinceEpoch,
    'active': active ? 1 : 0,
    'on_first': onFirst ? 1 : 0,
  };

  factory Recurring.fromMap(Map<String, Object?> m) => Recurring(
    id: m['id'] as String,
    title: m['title'] as String,
    type: TxType.values.byName(m['type'] as String),
    amount: (m['amount'] as num).toInt(),
    accountId: m['account_id'] as String,
    categoryId: m['category_id'] as String?,
    frequency: Frequency.values.byName(m['frequency'] as String),
    nextDue: DateTime.fromMillisecondsSinceEpoch(
      (m['next_due'] as num).toInt(),
    ),
    anchorDay: (m['anchor_day'] as num).toInt(),
    endDate: m['end_date'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch((m['end_date'] as num).toInt()),
    active: (m['active'] as num) == 1,
    onFirst: m['on_first'] == 1,
  );
}

/// A monthly spending limit on one category, on a note word, or on everything.
class Budget {
  final String id;
  String? categoryId;
  String? note; // matched inside an entry's note; with no category: overall
  int amount; // paise
  String? alerted; // 'yyyy-MM:level' already notified
  bool feeds; // what is left over can go into e-Gullak
  String? goalId; // the goal month end offers it to
  Budget({
    required this.id,
    this.categoryId,
    this.note,
    required this.amount,
    this.alerted,
    this.feeds = false,
    this.goalId,
  });

  bool get isOverall => categoryId == null && note == null;

  Map<String, Object?> toMap() => {
    'id': id,
    'category_id': categoryId,
    'note': note,
    'amount': amount,
    'alerted': alerted,
    'feeds': feeds ? 1 : 0,
    'goal_id': goalId,
  };

  factory Budget.fromMap(Map<String, Object?> m) => Budget(
    id: m['id'] as String,
    categoryId: m['category_id'] as String?,
    note: m['note'] as String?,
    amount: (m['amount'] as num).toInt(),
    alerted: m['alerted'] as String?,
    // missing in data saved before e-Gullak
    feeds: m['feeds'] == 1,
    goalId: m['goal_id'] as String?,
  );
}

/// 'yyyy-MM': sorts as text and does not move with the time zone.
String monthKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}';

DateTime monthOf(String key) =>
    DateTime(int.parse(key.substring(0, 4)), int.parse(key.substring(5)));

/// A budget as it stood in one month. What was spent is not kept: it follows
/// the entries.
class BudgetMonth {
  final String budgetId;
  final String month; // 'yyyy-MM'
  final String? categoryId;
  final String? note;
  final String name; // outlives the category
  final int amount; // paise
  final bool feeds;
  final bool estimated; // from before limits were saved: never adds money
  BudgetMonth({
    required this.budgetId,
    required this.month,
    this.categoryId,
    this.note,
    required this.name,
    required this.amount,
    this.feeds = false,
    this.estimated = false,
  });

  /// For the sums in budget.dart.
  Budget get budget => Budget(
    id: budgetId,
    categoryId: categoryId,
    note: note,
    amount: amount,
    feeds: feeds,
  );

  Map<String, Object?> toMap() => {
    'budget_id': budgetId,
    'month': month,
    'category_id': categoryId,
    'note': note,
    'name': name,
    'amount': amount,
    'feeds': feeds ? 1 : 0,
    'estimated': estimated ? 1 : 0,
  };

  factory BudgetMonth.fromMap(Map<String, Object?> m) => BudgetMonth(
    budgetId: m['budget_id'] as String,
    month: m['month'] as String,
    categoryId: m['category_id'] as String?,
    note: m['note'] as String?,
    name: m['name'] as String,
    amount: (m['amount'] as num).toInt(),
    feeds: m['feeds'] == 1,
    estimated: m['estimated'] == 1,
  );
}

/// One e-Gullak goal. [saved] is a tally: no account changes.
class Goal {
  final String id;
  String name;
  int target; // paise
  int saved; // paise
  DateTime? targetDate;
  String icon;
  int color;
  DateTime? brokenAt; // emptied and spent; kept in the finished list
  Goal({
    required this.id,
    required this.name,
    required this.target,
    this.saved = 0,
    this.targetDate,
    this.icon = 'savings',
    required this.color,
    this.brokenAt,
  });

  IconData get iconData => categoryIcons[icon] ?? Icons.savings;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'target': target,
    'saved': saved,
    'target_date': targetDate?.millisecondsSinceEpoch,
    'icon': icon,
    'color': color,
    'broken_at': brokenAt?.millisecondsSinceEpoch,
  };

  static DateTime? _date(Object? v) => v == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch((v as num).toInt());

  factory Goal.fromMap(Map<String, Object?> m) => Goal(
    id: m['id'] as String,
    name: m['name'] as String,
    target: (m['target'] as num).toInt(),
    saved: (m['saved'] as num).toInt(),
    targetDate: _date(m['target_date']),
    icon: m['icon'] as String,
    color: (m['color'] as num).toInt(),
    brokenAt: _date(m['broken_at']),
  );
}

DateTime nextOccurrence(DateTime d, Frequency f, {int? anchorDay}) {
  switch (f) {
    case Frequency.daily:
      return DateTime(d.year, d.month, d.day + 1);
    case Frequency.weekly:
      return DateTime(d.year, d.month, d.day + 7);
    case Frequency.monthly:
      final day = anchorDay ?? d.day;
      final lastDay = DateTime(d.year, d.month + 2, 0).day;
      return DateTime(d.year, d.month + 1, day > lastDay ? lastDay : day);
    case Frequency.yearly:
      final day = anchorDay ?? d.day;
      final lastDay = DateTime(d.year + 1, d.month + 1, 0).day;
      return DateTime(d.year + 1, d.month, day > lastDay ? lastDay : day);
  }
}

/// The date and day-of-month to store when a rule is saved from the editor.
/// If the date was left alone, the original day survives (a rule on the 31st
/// edited while it sits on Feb 28), and a paused rule being switched on skips
/// the dates it missed.
({DateTime nextDue, int anchorDay}) scheduleOnSave(
  Recurring? old, {
  required DateTime start,
  required Frequency frequency,
  required bool active,
  required DateTime today,
}) {
  // by day: after a time-zone change nextDue is no longer at midnight
  final sameDate =
      old != null &&
      start == DateTime(old.nextDue.year, old.nextDue.month, old.nextDue.day);
  final anchorDay = sameDate && frequency == old.frequency
      ? old.anchorDay
      : start.day;
  var nextDue = start;
  if (sameDate && !old.active && active) {
    while (nextDue.isBefore(today)) {
      nextDue = nextOccurrence(nextDue, frequency, anchorDay: anchorDay);
    }
  }
  return (nextDue: nextDue, anchorDay: anchorDay);
}

/// How much of a goal's money was taken from one budget's leftover.
typedef GoalSource = ({String goalId, String budgetId, int amount});
