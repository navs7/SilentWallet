import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/budget.dart';
import '../core/models.dart';
import '../core/repo.dart';
import '../util.dart';
import 'budgets_screen.dart' show BudgetRow;
import 'motion.dart';

String budgetStatus(int spent, int limit) => spent > limit
    ? 'Over by ${money(spent - limit, compact: true)}'
    : '${money(limit - spent, compact: true)} left';

/// Asks, then lets a month's leftover into e-Gullak: an estimated month, or
/// budgets that were set to Nothing when it was counted.
Future<void> _count(
  BuildContext context,
  String month,
  List<BudgetMonth> rows,
  List<Tx> txs,
) async {
  final repo = context.read<Repo>();
  final after = counted(rows, repo.budgets);
  if (!after.any((r) => r.feeds)) {
    return toast(
      context,
      'First set “Leftover goes to” on a budget that was there then.',
    );
  }
  final estimate = rows.any((r) => r.estimated);
  final left =
      monthLeftover(after, txs) - (estimate ? 0 : monthLeftover(rows, txs));
  final label = monthRange(monthOf(month)).label;
  final yes = await confirm(
    context,
    'Count $label?',
    '${estimate ? 'Only if the limits shown are the ones you had then. ' : ''}'
        '${money(left, compact: true)} ${estimate ? '' : 'more '}'
        'goes to e-Gullak. This cannot be undone.',
    ok: 'Count',
  );
  if (!yes) return;
  try {
    await repo.countMonth(month);
  } catch (_) {
    if (context.mounted) toast(context, 'Could not save.');
  }
}

/// Each ended month as a card: how it went, and every budget's limit as it was
/// with the expenses behind it. Budgets overlap, so there is no total across
/// them.
class BudgetHistory extends StatelessWidget {
  final List<Tx> txs; // every entry
  final DateTime today;
  const BudgetHistory({super.key, required this.txs, required this.today});

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final rows = repo.budgetMonths;
    final current = monthKey(today);
    final byMonth = <String, List<BudgetMonth>>{};
    for (final r in rows) {
      if (r.month.compareTo(current) < 0) (byMonth[r.month] ??= []).add(r);
    }
    if (byMonth.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'No past months yet. Each month is kept here once it ends.',
          textAlign: TextAlign.center,
        ),
      );
    }
    final saved = leftovers(rows, txs, today);
    final spent = <String, List<Tx>>{};
    for (final t in txs) {
      (spent[monthKey(t.date)] ??= []).add(t);
    }
    final months = byMonth.keys.toList()..sort((a, b) => b.compareTo(a));
    return Column(
      children: [
        for (final month in months)
          _MonthCard(
            key: ValueKey(month),
            month: month,
            rows: byMonth[month]!
              ..sort(
                (a, b) => a.budget.isOverall
                    ? -1
                    : b.budget.isOverall
                    ? 1
                    : a.name.compareTo(b.name),
              ),
            txs: spent[month] ?? const [],
            saved: saved[month] ?? 0,
          ),
      ],
    );
  }
}

class _MonthCard extends StatelessWidget {
  final String month;
  final List<BudgetMonth> rows; // overall first
  final List<Tx> txs; // that month's
  final int saved; // what it left for e-Gullak
  const _MonthCard({
    super.key,
    required this.month,
    required this.rows,
    required this.txs,
    required this.saved,
  });

  @override
  Widget build(BuildContext context) {
    final repo = context.read<Repo>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final estimate = rows.every((r) => r.estimated);
    final used = [for (final r in rows) spentOn(r.budget, txs)];
    var within = 0;
    for (final (i, r) in rows.indexed) {
      if (used[i] <= r.amount) within++;
    }
    // the ring is the overall budget if there was one, else budgets kept
    final overall = rows.first.budget.isOverall;
    final share = overall
        ? used.first / rows.first.amount
        : within / rows.length;
    final over = overall
        ? used.first > rows.first.amount
        : within < rows.length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        // no PageStorageKey: the scrolling entries inside would read its bool
        // as their scroll offset
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        leading: _Ring(
          share,
          // overlapping budgets have no common percentage: count the kept ones
          overall ? '${(share * 100).round()}%' : '$within/${rows.length}',
          over ? cs.error : cs.primary,
        ),
        title: Text(
          monthRange(monthOf(month)).label,
          style: theme.textTheme.titleMedium,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$within of ${rows.length} within limit'),
            if (estimate)
              const Text('Estimate: open it to count it')
            else if (saved > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.savings, size: 16, color: cs.primary),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${money(saved, compact: true)} for e-Gullak',
                      style: TextStyle(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
        children: [
          for (final (i, r) in rows.indexed) ...[
            const Divider(height: 1),
            BudgetRow(
              key: ValueKey('$month-${r.budgetId}'),
              budget: r.budget,
              // a renamed category shows its new name; a deleted one its old
              name: repo.category(r.categoryId)?.name ?? r.name,
              spent: used[i],
              txs: txs,
              editable: false,
            ),
          ],
          // an estimate needs a budget that still exists to switch on; a saved
          // month shows it only if counting would add money
          if (rows.any((r) => r.estimated)
              ? rows.any((r) => repo.budgets.any((b) => b.id == r.budgetId))
              : monthLeftover(counted(rows, repo.budgets), txs) > saved)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  key: Key('count-$month'),
                  onPressed: () => _count(context, month, rows, txs),
                  child: Text(
                    rows.any((r) => r.estimated)
                        ? 'Count this month'
                        : 'Count left-out budgets',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A share as a ring that fills when the card appears.
class _Ring extends StatelessWidget {
  final double share;
  final String label;
  final Color color;
  const _Ring(this.share, this.label, this.color);

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 48,
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: share.clamp(0, 1)),
      duration: motionless(context)
          ? Duration.zero
          : const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Stack(
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            value: v,
            strokeWidth: 5,
            strokeCap: StrokeCap.round,
            color: color,
            backgroundColor: Theme.of(context).colorScheme.outlineVariant,
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FittedBox(
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
