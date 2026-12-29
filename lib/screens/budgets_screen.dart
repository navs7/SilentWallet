import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/budget.dart';
import '../core/models.dart';
import '../core/repo.dart';
import '../services/notifications.dart';
import '../theme.dart';
import '../util.dart';
import 'limit_slider.dart';
import 'app_dropdown.dart';
import 'motion.dart';
import 'widgets.dart';

String _name(Repo repo, Budget b) => b.isOverall
    ? 'Overall'
    : b.note ?? repo.category(b.categoryId)?.name ?? 'Category';

/// Monthly limits and how much of each is used this month.
class BudgetsScreen extends StatefulWidget {
  const BudgetsScreen({super.key});
  @override
  State<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends State<BudgetsScreen> {
  // Read once per change (and again when the month turns).
  Future<List<Tx>>? _txs;
  (int, DateTime)? _seen;
  // the day and month can turn while the app is away
  late final _resume = AppLifecycleListener(onResume: () => setState(() {}));

  @override
  void initState() {
    super.initState();
    _resume;
  }

  @override
  void dispose() {
    _resume.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final today = DateTime.now();
    final month = monthRange(today);
    final key = (repo.version, month.from);
    if (_seen != key) {
      _seen = key;
      _txs = repo.txBetween(month.from, month.to);
    }
    return FutureBuilder<List<Tx>>(
      future: _txs,
      builder: (context, snap) {
        final txs = snap.data ?? const <Tx>[];
        final theme = Theme.of(context);
        final overall = repo.budgets.where((b) => b.isOverall);
        // closest to (or furthest past) the limit first
        final others =
            [
              for (final b in repo.budgets)
                if (!b.isOverall) (b, spentOn(b, txs)),
            ]..sort((a, b) {
              final used = (b.$2 / b.$1.amount).compareTo(a.$2 / a.$1.amount);
              if (used != 0) return used;
              return _name(
                repo,
                a.$1,
              ).toLowerCase().compareTo(_name(repo, b.$1).toLowerCase());
            });
        final days = DateTime(today.year, today.month + 1, 0).day;
        final pace = today.day / days;
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Budgets',
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('add-budget'),
                    onPressed: () => showBudgetEditor(context, null),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                // the day count explains the "today" mark on the bars
                '${month.label} · day ${today.day} of $days',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            if (repo.budgets.isEmpty) const _Empty(),
            for (final b in overall)
              _BudgetCard(
                budget: b,
                spent: spentOn(b, txs),
                today: today,
                pace: pace,
              ),
            if (others.isNotEmpty)
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, (b, spent)) in others.indexed) ...[
                      // keyed: rows re-sort, an open one must stay open
                      Column(
                        key: ValueKey(b.id),
                        children: [
                          if (i > 0) const Divider(height: 1),
                          _BudgetRow(
                            budget: b,
                            spent: spent,
                            pace: pace,
                            txs: txs,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      children: [
        const Text(
          'No budgets yet. Add a monthly limit for everything, one '
          'category, or a word in your notes.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('empty-overall'),
          onPressed: () =>
              showBudgetEditor(context, null, target: BudgetTarget.overall),
          child: const Text('Set monthly cap'),
        ),
        const SizedBox(height: 4),
        OutlinedButton(
          key: const Key('empty-category'),
          onPressed: () => showBudgetEditor(context, null),
          child: const Text('Add category budget'),
        ),
      ],
    ),
  );
}

String _status(int spent, int limit) => spent > limit
    ? 'Over by ${money(spent - limit, compact: true)}'
    : '${money(limit - spent, compact: true)} left';

/// Said in words as well as colour once 80% is reached.
String? _warning(int spent, int limit) => spent > limit
    ? null // the status already says "Over by"
    : spent == limit
    ? 'Used up'
    : budgetLevel(spent, limit) > 0
    ? 'Almost used'
    : null;

/// Share of the limit used, with a mark where today falls in the month.
Widget _bar(
  int spent,
  int limit,
  double pace, {
  required Color color,
  required Color track,
  required Color mark,
}) => SizedBox(
  height: 12,
  child: Stack(
    alignment: Alignment.center,
    children: [
      LinearProgressIndicator(
        value: (spent / limit).clamp(0, 1),
        minHeight: 6,
        borderRadius: BorderRadius.circular(9),
        color: color,
        backgroundColor: track,
      ),
      Align(
        alignment: Alignment(pace * 2 - 1, 0),
        child: Container(width: 2, height: 12, color: mark),
      ),
    ],
  ),
);

/// The overall limit: what is left, and what that allows per day.
class _BudgetCard extends StatelessWidget {
  final Budget budget;
  final int spent;
  final DateTime today;
  final double pace;
  const _BudgetCard({
    required this.budget,
    required this.spent,
    required this.today,
    required this.pace,
  });

  @override
  Widget build(BuildContext context) {
    final limit = budget.amount;
    final over = spent > limit;
    final level = budgetLevel(spent, limit);
    final state = over
        ? AppColors.heroOver
        : level > 0
        ? AppColors.heroWarning
        : null;
    final warning = _warning(spent, limit);
    // whole rupees: paise in a daily allowance are noise
    final perDay = safePerDay(limit, spent, today) ~/ 100 * 100;
    return HeroCard(
      key: Key('budget-${budget.id}'),
      onTap: () => showBudgetEditor(context, budget),
      corner: _BudgetMenu(budget, color: Colors.white70),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Overall budget',
                style: TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
            if (warning != null)
              Text(
                warning,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: state,
                ),
              ),
            const SizedBox(width: 34), // the menu sits here
          ],
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: RollingText(
            _status(spent, limit),
            value: (limit - spent).abs(),
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
              fontFeatures: kTabularFigures,
              color: over ? AppColors.heroOver : Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _bar(
          spent,
          limit,
          pace,
          color: state ?? AppColors.of(context).accent,
          track: Colors.white24,
          mark: Colors.white,
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: HeroStat(
                'Spent',
                '${money(spent, compact: true)} of '
                    '${money(limit, compact: true)}',
                rolling: spent,
              ),
            ),
            const SizedBox(width: 12),
            if (spent < limit)
              HeroStat(
                'Per day',
                money(perDay, compact: true),
                rolling: perDay,
                end: true,
              ),
          ],
        ),
      ],
    );
  }
}

class _BudgetRow extends StatefulWidget {
  final Budget budget;
  final int spent;
  final double pace;
  final List<Tx> txs; // this month, every budget's
  const _BudgetRow({
    required this.budget,
    required this.spent,
    required this.pace,
    required this.txs,
  });
  @override
  State<_BudgetRow> createState() => _BudgetRowState();
}

class _BudgetRowState extends State<_BudgetRow> {
  bool _open = false;

  void _toggle() => setState(() => _open = !_open);

  /// The expenses behind "spent", newest first, in their own scroll area.
  Widget _entries(Color color) {
    final txs = [
      for (final t in widget.txs)
        if (budgetCovers(widget.budget, t)) t,
    ]..sort((a, b) => b.date.compareTo(a.date));
    if (txs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Text('No expenses this month.'),
      );
    }
    return ScrollingEntries(txs: txs, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.read<Repo>();
    final cs = Theme.of(context).colorScheme;
    final budget = widget.budget;
    final spent = widget.spent;
    final c = repo.category(budget.categoryId);
    final color = c == null ? cs.primary : Color(c.color);
    final limit = budget.amount;
    final state = spent > limit
        ? cs.error
        : budgetLevel(spent, limit) > 0
        ? AppColors.of(context).warning
        : null;
    final warning = _warning(spent, limit);
    final dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    return Column(
      key: Key('budget-${budget.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwipeToDelete(
          ask: () async {
            final yes = await _askDelete(context);
            if (yes && mounted) setState(() => _open = false);
            return yes;
          },
          onDelete: () => repo.deleteBudget(budget.id),
          child: ListTile(
            onTap: _toggle,
            minVerticalPadding: 10,
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            horizontalTitleGap: 12,
            leading: IconBox(
              budget.note != null ? Icons.notes : c?.iconData ?? Icons.category,
              color,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('expand-${budget.id}'),
                  tooltip: _open ? 'Hide expenses' : 'Show expenses',
                  visualDensity: VisualDensity.compact,
                  onPressed: _toggle,
                  icon: AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: dur,
                    curve: Curves.easeOutCubic,
                    child: const Icon(Icons.expand_more),
                  ),
                ),
                _BudgetMenu(budget),
              ],
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // large text: the amount drops to its own line, never squeezed
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    Text(
                      _name(repo, budget),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _status(spent, limit),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontFeatures: kTabularFigures,
                        color: state,
                      ),
                    ),
                  ],
                ),
                _bar(
                  spent,
                  limit,
                  widget.pace,
                  color: state ?? cs.primary,
                  track: cs.outlineVariant,
                  mark: cs.onSurface,
                ),
                Text(
                  '${money(spent, compact: true)} of '
                  '${money(limit, compact: true)}'
                  '${warning == null ? '' : ' · $warning'}',
                  style: TextStyle(
                    fontSize: 12,
                    fontFeatures: kTabularFigures,
                    color: state ?? cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: dur,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? _entries(color)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Edit and Delete for one budget.
class _BudgetMenu extends StatelessWidget {
  final Budget budget;
  final Color? color;
  const _BudgetMenu(this.budget, {this.color});

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: Key('menu-${budget.id}'),
    tooltip: 'Budget options',
    icon: Icon(Icons.more_vert, color: color),
    onSelected: (v) => v == 'edit'
        ? showBudgetEditor(context, budget)
        : _confirmDelete(context, budget),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'edit', child: Text('Edit')),
      PopupMenuItem(value: 'delete', child: Text('Delete')),
    ],
  );
}

Future<bool> _askDelete(BuildContext context) =>
    confirm(context, 'Delete budget?', 'Your transactions stay as they are.');

/// Asks first. True once the budget is gone.
Future<bool> _confirmDelete(BuildContext context, Budget b) async {
  final repo = context.read<Repo>();
  final ok = await _askDelete(context);
  if (ok) await repo.deleteBudget(b.id);
  return ok;
}

Future<void> showBudgetEditor(
  BuildContext context,
  Budget? existing, {
  BudgetTarget? target,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _BudgetEditor(existing, target),
);

enum BudgetTarget { category, note, overall }

class _BudgetEditor extends StatefulWidget {
  final Budget? existing;
  final BudgetTarget? target; // preselected for a new budget
  const _BudgetEditor(this.existing, this.target);
  @override
  State<_BudgetEditor> createState() => _BudgetEditorState();
}

class _BudgetEditorState extends State<_BudgetEditor> {
  late BudgetTarget _target;
  String? _categoryId;
  final _note = TextEditingController();
  int? _picked; // the limit, once the user has moved it
  (Object, int?)? _average; // what it was worked out for, and the result
  List<Tx> _all = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final b = widget.existing;
    _target = b == null
        ? widget.target ?? BudgetTarget.category
        : b.categoryId != null
        ? BudgetTarget.category
        : b.isOverall
        ? BudgetTarget.overall
        : BudgetTarget.note;
    _categoryId = b?.categoryId;
    _note.text = b?.note ?? '';
    context.read<Repo>().allTx().then((all) {
      if (mounted) setState(() => _all = all);
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// The budget as filled in, or null while its target is missing.
  Budget? _draft(int amount) {
    final word = _note.text.trim();
    if (_target == BudgetTarget.category && _categoryId == null) return null;
    if (_target == BudgetTarget.note && word.isEmpty) return null;
    return Budget(
      id: widget.existing?.id ?? newId(),
      categoryId: _target == BudgetTarget.category ? _categoryId : null,
      note: _target == BudgetTarget.note ? word : null,
      amount: amount,
    );
  }

  /// Recent monthly spend on the chosen target. Scans every entry, so it is
  /// kept while the slider moves.
  int? _suggested() {
    final key = (_target, _categoryId, _note.text.trim(), _all);
    if (_average?.$1 != key) {
      final draft = _draft(0);
      _average = (
        key,
        draft == null ? null : suggestLimit(draft, _all, DateTime.now()),
      );
    }
    return _average!.$2;
  }

  // untouched: the saved amount, else the average, else ₹5,000
  int get _limit =>
      _picked ?? widget.existing?.amount ?? _suggested() ?? 500000;

  Future<void> _save() async {
    if (_saving) return;
    final amount = _limit;
    final b = _draft(amount);
    if (b == null) {
      return toast(
        context,
        _target == BudgetTarget.note ? 'Enter a word.' : 'Choose a category.',
      );
    }
    final repo = context.read<Repo>();
    final taken = repo.budgets.any(
      (o) =>
          o.id != b.id &&
          o.categoryId == b.categoryId &&
          o.note?.toLowerCase() == b.note?.toLowerCase(),
    );
    if (taken) return toast(context, 'You already have a budget for this.');
    _saving = true; // a second tap would save twice and pop two pages
    final first = repo.budgets.isEmpty;
    final now = DateTime.now();
    final month = monthRange(now);
    final txs = await repo.txBetween(month.from, month.to);
    // Already past a level: the screen shows it, so do not notify at once.
    b.alerted = alertKey(now, budgetLevel(spentOn(b, txs), amount));
    await repo.saveBudget(b);
    if (first) await Notifier.requestPermission();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final gone = await _confirmDelete(context, widget.existing!);
    if (gone && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final cats = repo.categories
        .where((c) => c.kind == TxType.expense)
        .toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? 'New budget' : 'Edit budget',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            SegmentedButton<BudgetTarget>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: BudgetTarget.category,
                  label: Text('Category'),
                ),
                ButtonSegment(value: BudgetTarget.note, label: Text('Note')),
                ButtonSegment(
                  value: BudgetTarget.overall,
                  label: Text('Overall'),
                ),
              ],
              selected: {_target},
              onSelectionChanged: (s) => setState(() => _target = s.first),
            ),
            const SizedBox(height: 12),
            if (_target == BudgetTarget.category)
              AppDropdown<String?>(
                key: const Key('budget-category'),
                label: 'Category',
                value: _categoryId,
                options: [
                  for (final c in cats)
                    AppOption(c.id, c.name, c.iconData, Color(c.color)),
                ],
                onChanged: (v) => setState(() => _categoryId = v),
              ),
            if (_target == BudgetTarget.note)
              TextField(
                key: const Key('budget-note'),
                controller: _note,
                decoration: fieldDecoration(
                  context,
                  'Word in the note',
                  helperText: 'Counts every expense whose note contains it',
                ),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 8),
            LimitSlider(
              value: _limit,
              saved: widget.existing?.amount,
              average: _suggested(),
              onChanged: (v) => setState(() => _picked = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (widget.existing != null)
                  TextButton(
                    key: const Key('budget-delete'),
                    onPressed: _delete,
                    child: const Text('Delete'),
                  ),
                const Spacer(),
                FilledButton(
                  key: const Key('budget-save'),
                  onPressed: _save,
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
