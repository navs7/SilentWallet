import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../core/budget.dart';
import '../core/models.dart';
import '../core/repo.dart';
import '../services/settings.dart';
import '../theme.dart';
import '../util.dart';
import 'app_dropdown.dart';
import 'motion.dart';
import 'widgets.dart';

// e-Gullak: a piggy bank on paper. Leftover budget goes into goals; no account
// changes.

String _amount(int paise) => money(paise, compact: true);

/// A budget's name as its latest month saved it, so deleted ones keep theirs.
String _budgetName(Repo repo, String id) {
  final row = repo.budgetMonths
      .where((r) => r.budgetId == id)
      .reduce((a, b) => a.month.compareTo(b.month) > 0 ? a : b);
  return repo.category(row.categoryId)?.name ?? row.name;
}

Map<String, int> _unsaved(Repo repo, List<Tx> txs, DateTime today) =>
    unsavedByBudget(
      repo.budgetMonths,
      txs,
      repo.goals,
      repo.budgets,
      repo.goalSources,
      today,
    );

/// An amount as typed into a field.
String _typed(int paise) =>
    (paise / 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.00$'), '');

/// The unsaved pot and the goals it fills.
class GullakView extends StatelessWidget {
  final List<Tx> txs; // every entry
  final DateTime today;
  const GullakView({super.key, required this.txs, required this.today});

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final cs = Theme.of(context).colorScheme;
    final saved = leftovers(repo.budgetMonths, txs, today);
    final pot = unsavedPot(saved, repo.goals);
    final unsaved = _unsaved(repo, txs, today);
    final open = repo.goals.where((g) => g.brokenAt == null).toList();
    final done = repo.goals.where((g) => g.brokenAt != null).toList()
      ..sort((a, b) => b.brokenAt!.compareTo(a.brokenAt!));
    final next = DateFormat('d MMMM yyyy')
        .format(DateTime(today.year, today.month + 1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GullakMonthCard(txs: txs, today: today),
        HeroCard(
          key: const Key('pot-card'),
          children: [
            Row(
              children: [
                Icon(
                  Icons.savings,
                  size: 18,
                  color: AppColors.of(context).accent,
                ),
                const SizedBox(width: 6),
                const Text(
                  'Unsaved leftover',
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
            RollingMoney(pot, color: Colors.white, size: 32),
            for (final e in unsaved.entries)
              Padding(
                key: Key('source-${e.key}'),
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _budgetName(repo, e.key),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _amount(e.value),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              saved.values.any((v) => v > 0)
                  ? 'From budgets that feed e-Gullak'
                  : repo.budgets.any((b) => b.feeds)
                  ? 'The next leftover arrives on $next'
                  : 'Edit a budget and set “Leftover goes to”',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        if (open.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                const Text(
                  'No goals yet. Name something you are saving for.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('empty-goal'),
                  onPressed: () => showGoalEditor(context, null),
                  child: const Text('Create goal'),
                ),
              ],
            ),
          )
        else
          for (final g in open)
            _GoalCard(
              key: ValueKey(g.id),
              goal: g,
              unsaved: unsaved,
              today: today,
            ),
        if (done.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 2),
            child: Text(
              'Finished',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Card(
            child: Column(
              children: [
                for (final g in done)
                  ListTile(
                    key: Key('finished-${g.id}'),
                    leading: IconBox(g.iconData, Color(g.color)),
                    title: Text(g.name),
                    subtitle: Text(
                      'Broken on '
                      '${DateFormat('d MMM yyyy').format(g.brokenAt!)}',
                    ),
                    trailing: Text(
                      _amount(g.saved),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Offered once a month ends with money left over. Nothing to show otherwise.
class GullakMonthCard extends StatefulWidget {
  final List<Tx> txs;
  final DateTime today;
  const GullakMonthCard({super.key, required this.txs, required this.today});

  @override
  State<GullakMonthCard> createState() => _GullakMonthCardState();
}

class _GullakMonthCardState extends State<GullakMonthCard> {
  String? _moved; // the month already moved, or moving

  /// One tap puts every linked leftover into its goal.
  Future<void> _move(List<GoalSource> amounts, String month) async {
    if (_moved == month) return; // a second tap would move it twice
    _moved = month;
    final repo = context.read<Repo>();
    try {
      await repo.depositGoals(amounts, done: month);
    } catch (_) {
      _moved = null;
      if (mounted) toast(context, 'Could not save.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final txs = widget.txs;
    final today = widget.today;
    final repo = context.watch<Repo>();
    final last = DateTime(today.year, today.month - 1);
    final key = monthKey(last);
    final saved = leftovers(repo.budgetMonths, txs, today);
    final offer = min(saved[key] ?? 0, unsavedPot(saved, repo.goals));
    if (offer <= 0) return const SizedBox.shrink();
    // shortcut: a month handled before database 8 is still in Settings, not in
    // backups; drop that check once January 2027 is past
    if (repo.gullakDone == key ||
        context.watch<Settings?>()?.gullakDone == key) {
      return const SizedBox.shrink();
    }
    final open = repo.goals.where((g) => g.brokenAt == null).toList();
    final moves = linkedMoves(
      repo.budgetMonths.where((r) => r.month == key),
      repo.budgets,
      repo.goals,
      txs.where((t) => monthKey(t.date) == key),
      offer,
      _unsaved(repo, txs, today),
    );
    final amounts = <GoalSource>[
      for (final m in moves)
        (goalId: m.goal.id, budgetId: m.row.budgetId, amount: m.amount),
    ];
    final moving = amounts.fold(0, (sum, a) => sum + a.amount);
    return Card(
      key: const Key('month-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_amount(offer)} of ${DateFormat('MMMM').format(last)}’s '
              'leftover is unsaved',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (moves.isEmpty)
              const Text('Put it in your e-Gullak?')
            else ...[
              for (final m in moves)
                Text(
                  '${_amount(m.amount)} from '
                  '${repo.category(m.row.categoryId)?.name ?? m.row.name} '
                  'to ${m.goal.name}',
                ),
              if (moving < offer) const Text('The rest stays unsaved.'),
            ],
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  key: const Key('month-later'),
                  onPressed: () => repo.setGullakDone(key),
                  child: const Text('Later'),
                ),
                if (moves.isNotEmpty)
                  FilledButton(
                    key: const Key('month-move'),
                    onPressed: () => _move(amounts, key),
                    child: const Text('Move'),
                  )
                else
                  FilledButton(
                    key: const Key('month-save'),
                    onPressed: () async {
                      if (open.isEmpty) return showGoalEditor(context, null);
                      if (await _showAmounts(
                        context,
                        open,
                        max: offer,
                        unsaved: _unsaved(repo, txs, today),
                      )) {
                        await repo.setGullakDone(key);
                      }
                    },
                    child: Text(open.isEmpty ? 'Create goal' : 'Add to goals'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  final Goal goal;
  final Map<String, int> unsaved; // by budget
  final DateTime today;
  const _GoalCard({
    super.key,
    required this.goal,
    required this.unsaved,
    required this.today,
  });

  int get _pot => unsaved.values.fold(0, (a, b) => a + b);

  Future<bool> _askDelete(BuildContext context) => confirm(
    context,
    'Delete goal?',
    'Its money goes back to your unsaved leftover.',
  );

  Future<void> _menu(BuildContext context, String choice) async {
    final repo = context.read<Repo>();
    switch (choice) {
      case 'add':
        await _showAmounts(
          context,
          [goal],
          max: _pot,
          unsaved: unsaved,
          bySource: true,
        );
      case 'take':
        await _showAmounts(context, [goal], max: goal.saved, takeOut: true);
      case 'edit':
        await showGoalEditor(context, goal);
      case 'break':
        final yes = await confirm(
          context,
          'Break this gullak?',
          'Use this once you have spent the savings. It moves to Finished '
              'and cannot be undone.',
          ok: 'Break',
        );
        if (yes) {
          await repo.saveGoal(
            Goal.fromMap(goal.toMap())..brokenAt = DateTime.now(),
          );
        }
      case 'delete':
        if (await _askDelete(context)) await repo.deleteGoal(goal.id);
    }
  }

  Widget _menuButton() => Builder(
    builder: (context) => PopupMenuButton<String>(
      key: Key('goal-menu-${goal.id}'),
      tooltip: 'Goal options',
      onSelected: (v) => _menu(context, v),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'take',
          enabled: goal.saved > 0,
          child: const Text('Take out'),
        ),
        const PopupMenuItem(value: 'edit', child: Text('Edit')),
        PopupMenuItem(
          value: 'break',
          enabled: goal.saved > 0,
          child: const Text('Break gullak'),
        ),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final repo = context.read<Repo>();
    final color = Color(goal.color);
    final perMonth = perMonthFor(goal, today);
    final by = goal.targetDate;
    final hint = goal.saved >= goal.target
        ? 'Goal reached'
        : perMonth == null
        ? null
        // due this month or overdue: no months left to spread it over
        : monthKey(by!).compareTo(monthKey(today)) <= 0
        ? '${_amount(goal.target - goal.saved)} to go · due '
              '${DateFormat('d MMM yyyy').format(by)}'
        : '${_amount(perMonth)} a month until '
              '${DateFormat('MMM yyyy').format(by)}';
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final share = goal.saved / goal.target;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SwipeToDelete(
        ask: () => _askDelete(context),
        onDelete: () => repo.deleteGoal(goal.id),
        child: InkWell(
          key: Key('goal-${goal.id}'),
          onTap: () => showGoalEditor(context, goal),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(goal.iconData, size: 20, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        goal.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    _menuButton(),
                  ],
                ),
                Row(
                  children: [
                    _Piggy(goal.saved, goal.target, color),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: RollingText(
                              _amount(goal.saved),
                              value: goal.saved,
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.6,
                                fontFeatures: kTabularFigures,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          Text(
                            'of ${_amount(goal.target)} · '
                            '${(share * 100).floor()}%',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          if (hint != null)
                            Text(
                              hint,
                              style: TextStyle(
                                fontSize: 12,
                                color: goal.saved >= goal.target
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            for (final b in repo.budgets)
                              if (b.goalId == goal.id && unsaved[b.id] != null)
                                '${_amount(unsaved[b.id]!)} from '
                                    '${_budgetName(repo, b.id)}',
                          ].join('\n'),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        key: Key('goal-add-${goal.id}'),
                        onPressed: _pot > 0
                            ? () => _menu(context, 'add')
                            : null,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add money'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A piggy bank that fills with water as far as the goal is saved. The water
/// rises and sloshes when the card is shown or money moves, then lies still. A
/// coin drops in when money is added.
class _Piggy extends StatefulWidget {
  final int saved;
  final int target;
  final Color color;
  const _Piggy(this.saved, this.target, this.color);

  @override
  State<_Piggy> createState() => _PiggyState();
}

class _PiggyState extends State<_Piggy> with SingleTickerProviderStateMixin {
  static const _size = 112.0;
  // it stops: an endless wave would drain the battery
  late final _water = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  double _from = 0;
  bool _coin = false;
  bool _shown = false; // on screen: not a hidden tab or a covered page

  double get _full => (widget.saved / widget.target).clamp(0.0, 1.0);

  double _level(double full, double t) =>
      _from + (full - _from) * Curves.easeOutCubic.transform(t);

  void _pour(double from, {bool coin = false}) {
    _from = from;
    _coin = coin;
    if (motionless(context)) {
      _water.value = 1;
    } else {
      _water.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_shown) _pour(0);
    _shown = shown;
  }

  @override
  void didUpdateWidget(_Piggy old) {
    super.didUpdateWidget(old);
    if (widget.saved == old.saved && widget.target == old.target) return;
    // carry on from where the water is
    final was = (old.saved / old.target).clamp(0.0, 1.0);
    _pour(_level(was, _water.value), coin: widget.saved > old.saved);
  }

  @override
  void dispose() {
    _water.dispose();
    super.dispose();
  }

  Widget _pig(Color color) => Icon(Icons.savings, size: _size, color: color);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: '${(_full * 100).floor()}% saved',
      child: SizedBox.square(
        dimension: _size,
        child: AnimatedBuilder(
          animation: _water,
          builder: (context, _) {
            final t = _water.value;
            final level = _level(_full, t);
            final swell = 1 - t; // the waves die down
            return Stack(
              children: [
                _pig(cs.outlineVariant),
                // a paler wave behind, out of step, for depth
                ClipPath(
                  clipper: _Water(level, t * 5 + 0.5, swell * 1.4),
                  child: _pig(widget.color.withValues(alpha: 0.45)),
                ),
                ClipPath(
                  clipper: _Water(level, t * 7, swell),
                  child: _pig(widget.color),
                ),
                if (_coin && _water.isAnimating && t < 0.35)
                  Align(
                    alignment: Alignment(
                      0,
                      -1 + Curves.easeInCubic.transform(t / 0.35) * 0.7,
                    ),
                    child: Icon(
                      Icons.monetization_on,
                      size: 24,
                      color: cs.primary,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Everything below a wavy surface. [level] is 0 to 1 of the piggy drawing,
/// which does not fill its icon box from edge to edge.
class _Water extends CustomClipper<Path> {
  final double level;
  final double phase; // in waves
  final double swell; // 0 is flat
  const _Water(this.level, this.phase, this.swell);

  @override
  Path getClip(Size size) {
    if (level <= 0) return Path();
    final bottom = size.height * 21 / 24;
    final top = size.height * 3 / 24;
    final surface = level >= 1 ? 0.0 : bottom - (bottom - top) * level;
    final height = level >= 1 ? 0.0 : size.height * 0.05 * swell;
    final path = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += 4) {
      final y = sin((x / size.width * 1.5 + phase) * 2 * pi);
      path.lineTo(x, surface + y * height);
    }
    return path
      ..lineTo(size.width, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_Water old) =>
      old.level != level || old.phase != phase || old.swell != swell;
}

/// Splits up to [max] across [goals] (or, with [takeOut], out of them). True if
/// something was saved.
/// Asks for amounts: one field per goal, or with [bySource] (one goal) one per
/// budget holding unsaved money. [max] is the most in total.
Future<bool> _showAmounts(
  BuildContext context,
  List<Goal> goals, {
  required int max,
  Map<String, int> unsaved = const {},
  bool bySource = false,
  bool takeOut = false,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AmountSheet(goals, max, unsaved, bySource, takeOut),
    ) ??
    false;

class _AmountSheet extends StatefulWidget {
  final List<Goal> goals;
  final int max;
  final Map<String, int> unsaved; // by budget
  final bool bySource;
  final bool takeOut;
  const _AmountSheet(
    this.goals,
    this.max,
    this.unsaved,
    this.bySource,
    this.takeOut,
  );

  @override
  State<_AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<_AmountSheet> {
  // a field per budget when [bySource], else per goal
  late final List<({String id, String label, int max})> _rows;
  late final List<TextEditingController> _fields;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final repo = context.read<Repo>();
    if (!widget.bySource) {
      _rows = [
        for (final g in widget.goals)
          (id: g.id, label: g.name, max: widget.max),
      ];
      _fields = [for (final _ in _rows) TextEditingController()];
      return;
    }
    final goal = widget.goals.single;
    bool linked(String id) =>
        repo.budgets.any((b) => b.id == id && b.goalId == goal.id);
    // linked budgets on top, where the keyboard cannot hide them
    _rows = [
      for (final first in [true, false])
        for (final e in widget.unsaved.entries)
          if (linked(e.key) == first)
            (id: e.key, label: _budgetName(repo, e.key), max: e.value),
    ];
    // filled in with the linked budgets' money, as far as the goal needs it
    var need = goal.target - goal.saved;
    _fields = [
      for (final r in _rows)
        () {
          final fill = linked(r.id) ? min(r.max, need) : 0;
          if (fill <= 0) return TextEditingController();
          need -= fill;
          return TextEditingController(text: _typed(fill));
        }(),
    ];
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  /// What is typed, by row, and what is wrong with it.
  ({Map<String, int> amounts, int total, String? problem}) _typedIn() {
    final amounts = <String, int>{};
    var total = 0;
    String? problem;
    for (final (i, r) in _rows.indexed) {
      final v = parseBalance(_fields[i].text);
      if (v == null || v < 0) {
        problem ??= 'Enter a valid amount.';
        continue;
      }
      if (widget.bySource && v > r.max) {
        problem ??= 'Only ${_amount(r.max)} is there from ${r.label}.';
      }
      if (v > 0) amounts[r.id] = v;
      total += v;
    }
    if (total > widget.max) {
      problem ??= 'Only ${_amount(widget.max)} is there.';
    }
    return (amounts: amounts, total: total, problem: problem);
  }

  Future<void> _save() async {
    final typed = _typedIn();
    if (_saving || typed.total == 0 || typed.problem != null) return;
    _saving = true; // a second tap would add twice
    final repo = context.read<Repo>();
    try {
      if (widget.takeOut) {
        await repo.takeFromGoal(widget.goals.single.id, typed.total);
      } else if (widget.bySource) {
        await repo.depositGoals([
          for (final e in typed.amounts.entries)
            (goalId: widget.goals.single.id, budgetId: e.key, amount: e.value),
        ]);
      } else {
        await repo.depositGoals(
          drawFrom(typed.amounts, widget.unsaved, repo.budgets),
        );
      }
    } catch (_) {
      _saving = false;
      if (mounted) setState(() => _error = 'Could not save.');
      return;
    }
    if (mounted) Navigator.pop(context, true);
  }

  /// A name, what it can give, and the amount taken from it on the right.
  Widget _row(int i) {
    final r = _rows[i];
    final theme = Theme.of(context);
    // goal rows share one pot: "all" is what the other rows have not taken
    final shared = !widget.bySource && !widget.takeOut;
    var room = r.max;
    if (shared) {
      for (final (j, f) in _fields.indexed) {
        if (j != i) room -= max(0, parseBalance(f.text) ?? 0);
      }
    }
    final all = _typed(max(0, room));
    final full = _fields[i].text.isNotEmpty && _fields[i].text == all;
    final toGo = shared ? widget.goals[i].target - widget.goals[i].saved : 0;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r.label, style: theme.textTheme.titleMedium),
              Text(
                widget.takeOut
                    ? '${_amount(r.max)} saved'
                    : !shared
                    ? '${_amount(r.max)} unsaved'
                    : toGo > 0
                    ? '${_amount(toGo)} to go'
                    : 'Goal reached',
                style: theme.textTheme.bodySmall,
              ),
              TextButton(
                key: Key('all-${r.id}'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 36),
                  alignment: Alignment.centerLeft,
                ),
                onPressed: !full && room <= 0
                    ? null
                    : () => setState(() {
                        _fields[i].text = full ? '' : all;
                        _error = null;
                      }),
                child: Text(full ? 'Clear' : 'Use all'),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 140,
          child: TextField(
            key: Key('${widget.bySource ? 'from' : 'amount'}-${r.id}'),
            controller: _fields[i],
            // with an amount filled in, Save is the next step, not typing
            autofocus: i == 0 && _fields[i].text.isEmpty,
            textAlign: TextAlign.end,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              prefixText: '₹ ',
              hintText: '0',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              isDense: true,
            ),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final typed = _typedIn();
    final problem = typed.problem ?? _error;
    final ready = typed.total > 0 && typed.problem == null;
    // one goal: show where it will stand
    final goal = widget.bySource || widget.takeOut ? widget.goals.single : null;
    final after = goal == null
        ? 0
        : goal.saved + (widget.takeOut ? -typed.total : typed.total);
    final verb = widget.takeOut ? 'Take out' : 'Add';
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      // the total and button stay in view while the rows scroll, unless the
      // keyboard or large text leaves too little room for that
      child: LayoutBuilder(
        builder: (context, box) {
          final rows = <Widget>[
            Text(
              widget.takeOut
                  ? 'Take out of ${goal!.name}'
                  : goal == null
                  ? 'Add to your goals'
                  : 'Add to ${goal.name}',
              style: theme.textTheme.titleLarge,
            ),
            Text(
              widget.takeOut
                  ? 'It goes back to your unsaved leftover'
                  : goal == null
                  ? '${_amount(widget.max)} to share out'
                  : 'Choose how much to take from each budget',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            for (final (i, _) in _rows.indexed) ...[
              const SizedBox(height: 20),
              _row(i),
            ],
          ];
          final footer = <Widget>[
            const SizedBox(height: 20),
            Container(
              key: const Key('amount-total'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                // outlined: the sheet itself is the same colour as a fill
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(widget.takeOut ? 'Taking out' : 'Total to add'),
                      Text(
                        _amount(typed.total),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: problem == null ? cs.primary : cs.error,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (goal == null)
                    Text(
                      '${_amount(max(0, widget.max - typed.total))} '
                      'stays unsaved',
                      style: theme.textTheme.bodySmall,
                    )
                  else ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (after / goal.target).clamp(0.0, 1.0),
                        minHeight: 8,
                        color: Color(goal.color),
                        backgroundColor: cs.outlineVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${goal.name} will have ${_amount(max(0, after))} '
                      'of ${_amount(goal.target)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(problem, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('amount-save'),
              onPressed: ready ? _save : null,
              child: Text(
                typed.total > 0 ? '$verb ${_amount(typed.total)}' : verb,
              ),
            ),
          ];
          Widget column(List<Widget> children) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
          return box.maxHeight < MediaQuery.textScalerOf(context).scale(340)
              ? SingleChildScrollView(child: column([...rows, ...footer]))
              : column([
                  Flexible(child: SingleChildScrollView(child: column(rows))),
                  ...footer,
                ]);
        },
      ),
    );
  }
}

/// The add / edit sheet for a goal. What is saved in it is not edited here.
Future<void> showGoalEditor(BuildContext context, Goal? existing) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _GoalEditor(existing),
    );

class _GoalEditor extends StatefulWidget {
  final Goal? existing;
  const _GoalEditor(this.existing);

  @override
  State<_GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<_GoalEditor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _target = TextEditingController(
    text: widget.existing == null
        ? ''
        : (widget.existing!.target / 100)
              .toStringAsFixed(2)
              .replaceFirst(RegExp(r'\.00$'), ''),
  );
  late String _icon = widget.existing?.icon ?? 'savings';
  late int _color = widget.existing?.color ?? categoryColors.first;
  late DateTime? _by = widget.existing?.targetDate;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final first = dayOf(DateTime.now());
    final by = _by;
    final picked = await showDatePicker(
      context: context,
      initialDate: by == null || by.isBefore(first) ? first : by,
      firstDate: first,
      lastDate: DateTime(first.year + 30),
    );
    if (picked != null && mounted) setState(() => _by = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final target = parseAmount(_target.text);
    if (name.isEmpty) return setState(() => _error = 'Enter a name.');
    if (target == null || target == 0) {
      return setState(() => _error = 'Enter a target amount.');
    }
    _saving = true;
    final old = widget.existing;
    try {
      await context.read<Repo>().saveGoal(
        Goal(
          id: old?.id ?? newId(),
          name: name,
          target: target,
          saved: old?.saved ?? 0,
          targetDate: _by,
          icon: _icon,
          color: _color,
        ),
      );
    } catch (_) {
      _saving = false;
      if (mounted) setState(() => _error = 'Could not save.');
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Padding(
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
            widget.existing == null ? 'New goal' : 'Edit goal',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('goal-name'),
            controller: _name,
            autofocus: widget.existing == null,
            textCapitalization: TextCapitalization.sentences,
            decoration: fieldDecoration(context, 'Saving for'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('goal-target'),
            controller: _target,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: fieldDecoration(context, 'Target', prefixText: '₹ '),
          ),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('goal-date'),
                    onPressed: _pickDate,
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(
                      _by == null
                          ? 'Target date (optional)'
                          : 'By ${DateFormat('d MMM yyyy').format(_by!)}',
                    ),
                  ),
                ),
              ),
              if (_by != null)
                IconButton(
                  tooltip: 'Remove date',
                  onPressed: () => setState(() => _by = null),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          const SizedBox(height: 8),
          IconColorPicker(
            icon: _icon,
            color: _color,
            onIcon: (v) => setState(() => _icon = v),
            onColor: (v) => setState(() => _color = v),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              key: const Key('goal-save'),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
    ),
  );
}
