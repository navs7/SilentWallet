import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/repo.dart';
import '../core/search.dart';
import '../services/lock.dart';
import '../theme.dart';
import '../util.dart';
import 'search_filter_sheet.dart';
import 'tx_edit.dart';
import 'motion.dart';
import 'widgets.dart';

class TxListScreen extends StatefulWidget {
  /// Shared with the home screen so the back gesture can close the search box.
  final ValueNotifier<bool> searchOpen;
  const TxListScreen({super.key, required this.searchOpen});
  @override
  State<TxListScreen> createState() => _TxListScreenState();
}

class _TxListScreenState extends State<TxListScreen>
    with TickerProviderStateMixin {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  String _search = ''; // what is typed
  String _query = ''; // what is searched: the typing, once it pauses
  Timer? _pause;
  Object? _futureKey;
  // What the list shows. Entries in [_leaving] are deleted and folding away.
  List<Tx>? _rows;
  Object? _view; // which month or search [_rows] answers
  final _leaving = <String>{};
  // rows drop in one after another on the first load and on a new month
  static const _step = 40, _fade = 240, _staggered = 14;
  late final _cascade = AnimationController(vsync: this, value: 1);
  DateTime? _cascaded;
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  SearchFilters _filters = SearchFilters();
  final _swiped = <String>{}; // removed by hand, so already off screen
  // 0 = search button only, 1 = search box fills the header row.
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: widget.searchOpen.value ? 1 : 0,
  );

  bool get _searching => widget.searchOpen.value;

  @override
  void initState() {
    super.initState();
    widget.searchOpen.addListener(_onSearchFlag);
  }

  @override
  void dispose() {
    widget.searchOpen.removeListener(_onSearchFlag);
    _pause?.cancel();
    _cascade.dispose();
    _expand.dispose();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onSearchFlag() {
    if (!mounted) return;
    widget.searchOpen.value ? _expand.forward() : _expand.reverse();
    setState(() {
      if (!widget.searchOpen.value) {
        _pause?.cancel();
        _search = _query = '';
        _filters = SearchFilters();
        _ctl.clear();
        _focus.unfocus();
      }
    });
  }

  void _show(List<Tx> txs, Object view) {
    final old = _rows;
    if (old != null && view == _view) {
      // same question, fewer answers: keep the deleted ones while they fold
      final kept = {for (final t in txs) t.id};
      _leaving.removeAll(kept);
      final rows = [...txs];
      for (final (i, t) in old.indexed) {
        if (kept.contains(t.id)) continue;
        _leaving.add(t.id);
        rows.insert(i < rows.length ? i : rows.length, t);
      }
      _rows = rows;
    } else {
      _leaving.clear();
      _swiped.clear();
      _rows = txs;
      _view = view;
      if (!_searching && _cascaded != _month) {
        _cascaded = _month;
        final n = txs.length.clamp(1, _staggered);
        _cascade.duration = Duration(milliseconds: _step * (n - 1) + _fade);
        if (motionless(context)) {
          _cascade.value = 1;
        } else {
          _cascade.forward(from: 0);
        }
      }
    }
  }

  void _gone(String id) => setState(() {
    _rows?.removeWhere((t) => t.id == id);
    _leaving.remove(id);
    _swiped.remove(id); // restored from a backup, it is an ordinary row again
  });

  Future<void> _swipedAway(Tx t) async {
    // out of the tree in this frame: a dismissed row may not be built again
    setState(() => _leaving.add(t.id));
    _swiped.add(t.id);
    try {
      await context.read<Repo>().deleteTx(t);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _leaving.remove(t.id);
        _swiped.remove(t.id);
        _futureKey = null; // read again: the row may have finished folding
      });
      toast(context, 'Could not delete.');
    }
  }

  /// Fades and lifts [child] in as the [n]th row of the cascade.
  Widget _dropIn(int n, Widget child, {bool slide = true}) {
    final total = _cascade.duration?.inMilliseconds ?? _fade;
    final from = n >= _staggered ? 0 : n * _step;
    // drive, not CurvedAnimation: nothing to dispose on every rebuild
    final a = _cascade.drive(
      CurveTween(
        curve: Interval(
          (from / total).clamp(0.0, 1.0),
          n >= _staggered ? 1 : ((from + _fade) / total).clamp(0.0, 1.0),
          curve: Curves.easeOutCubic,
        ),
      ),
    );
    if (!slide) return FadeTransition(opacity: a, child: child);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.2),
          end: Offset.zero,
        ).animate(a),
        child: child,
      ),
    );
  }

  Widget _row(Tx t) {
    final cs = Theme.of(context).colorScheme;
    if (_swiped.contains(t.id)) {
      // holds the row's place while it folds
      return Material(
        color: cs.errorContainer,
        child: Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: TxTile(tx: t),
        ),
      );
    }
    return Dismissible(
      key: ValueKey('swipe-${t.id}'),
      direction: DismissDirection.endToStart,
      resizeDuration: null, // [Collapsing] does the folding
      confirmDismiss: (_) =>
          confirm(context, 'Delete transaction?', 'This cannot be undone.'),
      onDismissed: (_) => _swipedAway(t),
      background: ColoredBox(
        color: cs.errorContainer,
        child: Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Icon(Icons.delete_outline, color: cs.onErrorContainer),
          ),
        ),
      ),
      child: TxTile(tx: t),
    );
  }

  void _shift(int d) =>
      setState(() => _month = DateTime(_month.year, _month.month + d));

  Future<void> _openFilters() async {
    _focus.unfocus();
    final r = await showSearchFilterSheet(context, _filters);
    if (r != null && mounted) setState(() => _filters = r);
  }

  /// Month row with the search button at its right. Searching grows the box
  /// out of that button over the row: the row underneath is never re-laid out.
  Widget _header(DateRange range) {
    return SizedBox(
      height: 48,
      child: AnimatedBuilder(
        animation: _expand,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(_expand.value);
          return LayoutBuilder(
            builder: (context, box) {
              final full = box.maxWidth;
              return Stack(
                children: [
                  // Keys: when the month row is dropped at t == 1 the panel must
                  // keep its element, or the text box loses focus (keyboard shuts).
                  if (t < 1)
                    Positioned.fill(
                      key: const ValueKey('month-row'),
                      child: IgnorePointer(
                        ignoring: t > 0,
                        child: Opacity(
                          opacity: 1 - t,
                          child: _monthRow(range, showSearch: t == 0),
                        ),
                      ),
                    ),
                  if (t > 0)
                    Positioned.fill(
                      key: const ValueKey('search-panel'),
                      child: ClipRect(
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: (48 + (full - 48) * t) / full,
                          child: SizedBox(
                            width: full,
                            child: Opacity(
                              opacity: t,
                              child: ColoredBox(
                                color: Theme.of(context)
                                    .scaffoldBackgroundColor,
                                child: _searchRow(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _monthRow(DateRange range, {required bool showSearch}) => Row(
    children: [
      IconButton(
        onPressed: () => _shift(-1),
        icon: const Icon(Icons.chevron_left),
      ),
      Flexible(
        child: Text(
          range.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      IconButton(
        onPressed: () => _shift(1),
        icon: const Icon(Icons.chevron_right),
      ),
      const Spacer(),
      if (showSearch)
        IconButton(
          tooltip: 'Search',
          onPressed: () => widget.searchOpen.value = true,
          icon: const Icon(Icons.search),
        )
      else
        const SizedBox(width: 48),
    ],
  );

  Widget _searchRow() => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _ctl,
          focusNode: _focus,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search notes, categories, accounts, amounts',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) {
            _search = v;
            _pause?.cancel();
            _pause = Timer(
              const Duration(milliseconds: 250),
              () => setState(() => _query = _search),
            );
          },
        ),
      ),
      IconButton(
        tooltip: 'Filters',
        onPressed: _openFilters,
        icon: Badge(
          isLabelVisible: _filters.isActive,
          child: const Icon(Icons.tune),
        ),
      ),
      IconButton(
        tooltip: 'Close search',
        onPressed: () => widget.searchOpen.value = false,
        icon: const Icon(Icons.close),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final range = monthRange(_month);
    final hasQuery =
        _searching && (_query.trim().isNotEmpty || _filters.isActive);
    // One query per change of what is asked, not one per rebuild. A covered
    // page waits, so what changed is seen changing on return.
    final key = (repo.version, _month, _searching, _query, _filters);
    // nothing is read behind the lock screen, so the motion is seen
    final locked = context.watch<LockController?>()?.locked ?? false;
    if (!locked &&
        _futureKey != key &&
        (_rows == null || TickerMode.valuesOf(context).enabled)) {
      _futureKey = key;
      final view = (_month, _searching, _query, _filters);
      (hasQuery
              ? repo.search(_query, filters: _filters) // any date unless set
              : _searching
              ? Future.value(const <Tx>[])
              : repo.txBetween(range.from, range.to))
          .then((txs) {
            if (mounted && _futureKey == key) setState(() => _show(txs, view));
          });
    }

    final rows = _rows ?? const <Tx>[];
    var income = 0, expense = 0, count = 0;
    for (final t in rows) {
      if (_leaving.contains(t.id)) continue;
      count++;
      if (t.type == TxType.income) income += t.amount;
      if (t.type == TxType.expense) expense += t.amount;
    }
    final groups = <DateTime, List<Tx>>{};
    for (final t in rows) {
      groups.putIfAbsent(dayOf(t.date), () => []).add(t);
    }
    final days = groups.keys.toList()..sort((a, b) => b.compareTo(a));
    final order = <String, int>{}; // each row's turn in the cascade
    for (final d in days) {
      for (final t in groups[d]!) {
        order[t.id] = order.length;
      }
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: _header(range),
          ),
        ),
        if (_searching && _filters.isActive)
          SliverToBoxAdapter(
            child: FilterChips(
              filters: _filters,
              onChanged: (f) => setState(() => _filters = f),
            ),
          ),
        if (!_searching)
          SliverToBoxAdapter(
            child: _MonthHero(month: _month, income: income, expense: expense),
          ),
        if (hasQuery) ...[
          SliverToBoxAdapter(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    _Stat('Income', income, AppColors.of(context).income),
                    _Stat(
                      'Expense',
                      expense,
                      Theme.of(context).colorScheme.onSurface,
                    ),
                    _Stat(
                      'Net',
                      income - expense,
                      Theme.of(context).colorScheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (hasQuery && _rows != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
                child: Text(
                  '$count result${count == 1 ? '' : 's'}${_filters.hasPeriod ? '' : ' across all dates'}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
        ],
        if (_rows != null && rows.isEmpty && (!_searching || hasQuery))
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                hasQuery
                    ? (_search.trim().isEmpty
                          ? 'No transactions match these filters.'
                          : 'No transactions match "${_search.trim()}".')
                    : 'No transactions this month.\nTap + to record one.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        SliverList.builder(
          itemCount: days.length,
          itemBuilder: (context, i) {
            final d = days[i];
            final list = groups[d]!;
            var net = 0;
            for (final t in list) {
              if (_leaving.contains(t.id)) continue;
              if (t.type == TxType.income) net += t.amount;
              if (t.type == TxType.expense) net -= t.amount;
            }
            final headStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            );
            // search results span years, so they keep the year
            final near = dayLabel(d);
            final label = _searching || near == 'Today' || near == 'Yesterday'
                ? near
                : DateFormat('EEE, d MMM').format(d);
            return Collapsing(
              key: ValueKey(d),
              leaving: list.every((t) => _leaving.contains(t.id)),
              child: _dropIn(
                order[list.first.id]!,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      key: Key('day-header-${d.year}-${d.month}-${d.day}'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          Expanded(child: Text(label, style: headStyle)),
                          Text(
                            // spending is the norm; only a gain is marked
                            '${net > 0 ? '+' : ''}${money(net.abs(), compact: true)}',
                            style: headStyle?.copyWith(
                              fontFeatures: kTabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Card(
                      key: Key('day-card-${d.year}-${d.month}-${d.day}'),
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final (n, t) in list.indexed)
                            Collapsing(
                              key: ValueKey(t.id),
                              leaving: _leaving.contains(t.id),
                              onGone: () => _gone(t.id),
                              child: _dropIn(
                                order[t.id]!,
                                Column(
                                  children: [
                                    if (n > 0) const Divider(height: 1),
                                    _row(t),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                // a tall block must not lurch; its rows already slide
                slide: false,
              ),
            );
          },
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 76)),
      ],
    );
  }
}

/// What is left of the month's income. With no income it leads with spending.
class _MonthHero extends StatelessWidget {
  final DateTime month;
  final int income, expense;
  const _MonthHero({
    required this.month,
    required this.income,
    required this.expense,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final when = month == DateTime(now.year, now.month)
        ? 'this month'
        : 'in ${DateFormat('MMMM').format(month)}';
    final left = income - expense;
    final label = income == 0
        ? 'Spent $when'
        : (left < 0 ? 'Over income $when' : 'Left $when');
    return HeroCard(
      key: const Key('month-hero'),
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: Colors.white70),
        ),
        RollingMoney(income == 0 ? expense : left.abs(), color: Colors.white),
        if (income > 0) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (expense / income).clamp(0.0, 1.0),
            minHeight: 6,
            borderRadius: BorderRadius.circular(9),
            color: AppColors.of(context).accent,
            backgroundColor: Colors.white24,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              HeroStat(
                'Spent',
                money(expense, compact: true),
                rolling: expense,
              ),
              HeroStat('Income', money(income, compact: true), end: true),
            ],
          ),
        ],
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final int paise;
  final Color color;
  const _Stat(this.label, this.paise, this.color);
  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        FittedBox(
          child: Text(
            money(paise, compact: true),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontFeatures: kTabularFigures,
            ),
          ),
        ),
      ],
    ),
  );
}

class TxTile extends StatelessWidget {
  final Tx tx;
  final bool dated; // for lists with no date headers
  const TxTile({super.key, required this.tx, this.dated = false});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<Repo>();
    final cs = Theme.of(context).colorScheme;
    final cat = repo.category(tx.categoryId);
    final acc = repo.account(tx.accountId)?.name ?? '?';
    final isTransfer = tx.type == TxType.transfer;
    // only income is coloured, so it stands out among the spending
    final color = switch (tx.type) {
      TxType.income => AppColors.of(context).income,
      TxType.expense => cs.onSurface,
      TxType.transfer => cs.primary,
    };
    final sign = tx.type == TxType.income ? '+' : '';
    final note = tx.note.trim();
    final kind = isTransfer ? 'Transfer' : (cat?.name ?? 'Uncategorized');
    final route = '$acc → ${repo.account(tx.toAccountId)?.name ?? '?'}';
    // Main text is the note; the category (and account) go underneath. With no
    // note, the category becomes the main text.
    final title = note.isNotEmpty ? note : kind;
    final subtitle = isTransfer
        ? route
        : (note.isNotEmpty ? '$kind • $acc' : acc);
    final day = tx.date.year == DateTime.now().year ? 'd MMM' : 'd MMM yy';
    return ListTile(
      key: Key('tx-row-${tx.id}'),
      leading: IconBox(
        isTransfer ? Icons.swap_horiz : (cat?.iconData ?? Icons.category),
        isTransfer ? cs.primary : Color(cat?.color ?? 0xFF90A4AE),
      ),
      title: Text(
        title,
        maxLines: dated ? 2 : 1, // the unfolded panel is narrower
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        dated ? '${DateFormat(day).format(tx.date)} · $subtitle' : subtitle,
        maxLines: dated ? 2 : 1, // the unfolded panel is narrower
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tx.comment.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: tx.comment.trim(),
                child: Icon(
                  Icons.chat_bubble_outline,
                  key: Key('comment-icon-${tx.id}'),
                  size: 16,
                ),
              ),
            ),
          if (tx.receipt != null)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(Icons.receipt, size: 18),
            ),
          if (tx.recurringId != null)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(Icons.repeat, size: 18),
            ),
          Text(
            '$sign${money(tx.amount, compact: true)}',
            style: TextStyle(
              color: color,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              fontFeatures: kTabularFigures,
            ),
          ),
        ],
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TxEditScreen(existing: tx)),
      ),
    );
  }
}
