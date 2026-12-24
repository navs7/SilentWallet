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
