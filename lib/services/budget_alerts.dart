import 'dart:async';

import '../core/budget.dart';
import '../core/models.dart';
import '../core/repo.dart';
import '../util.dart';
import 'notifications.dart';

/// Notifies once per month when a budget reaches 80% and again at 100%.
class BudgetAlerts {
  final Repo repo;
  final Future<void> Function(int slot, String body) show;
  final DateTime Function() clock;
  final Duration debounce;

  Timer? _timer;
  Future<void> _queue = Future.value();

  BudgetAlerts(
    this.repo, {
    Future<void> Function(int slot, String body)? show,
    DateTime Function()? clock,
    this.debounce = const Duration(seconds: 1),
  }) : show = show ?? Notifier.showBudgetAlert,
       clock = clock ?? DateTime.now;

  Future<void> start() {
    repo.addListener(_changed);
    return check();
  }

  void dispose() {
    _timer?.cancel();
    repo.removeListener(_changed);
  }

  void _changed() {
    _timer?.cancel();
    _timer = Timer(debounce, check);
  }

  /// Calls run one after another, so one crossing is never announced twice.
  Future<void> check() {
    _queue = _queue.then((_) => _check()).catchError((_) {});
    return _queue;
  }

  Future<void> _check() async {
    if (repo.budgets.isEmpty) return;
    final now = clock();
    final month = monthRange(now);
    final txs = await repo.txBetween(month.from, month.to);
    for (final b in [...repo.budgets]) {
      final level = budgetLevel(spentOn(b, txs), b.amount);
      if (level <= _sent(b, now)) continue;
      // no amounts: the notification can show while the app is locked
      final name = b.isOverall
          ? 'Your monthly budget'
          : 'Your ${b.note ?? repo.category(b.categoryId)?.name ?? ''} budget';
      await show(
        b.id.hashCode.abs(),
        level == 100
            ? '$name is used up for this month.'
            : '$name is more than 80% used.',
      );
      await repo.markAlerted(b, alertKey(now, level));
    }
  }

  /// The level already announced for this month.
  int _sent(Budget b, DateTime now) {
    for (final level in const [100, 80]) {
      if (b.alerted == alertKey(now, level)) return level;
    }
    return 0;
  }
}
