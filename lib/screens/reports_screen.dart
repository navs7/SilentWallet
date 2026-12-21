import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/repo.dart';
import '../theme.dart';
import '../util.dart';
import 'widgets.dart';

enum _Mode { month, year, custom, all }

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  _Mode _mode = _Mode.month;
  TxType _kind = TxType.expense;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _year = DateTime.now().year;
  DateTimeRange? _custom;

  static final _first = DateTime(2000);

  DateRange _range() {
    switch (_mode) {
      case _Mode.month:
        return monthRange(_month);
      case _Mode.year:
        return DateRange(DateTime(_year), DateTime(_year + 1), '$_year');
      case _Mode.custom:
        final c = _custom!;
        final f = DateFormat('d MMM yyyy');
        return DateRange(
          dayOf(c.start),
          dayOf(c.end).add(const Duration(days: 1)),
          '${f.format(c.start)} – ${f.format(c.end)}',
        );
      case _Mode.all:
        return DateRange(_first, DateTime(DateTime.now().year + 2), 'All time');
    }
  }

  /// Months shown in the trend chart for the current selection.
  List<DateTime> _trendMonths() {
    final now = DateTime.now();
    List<DateTime> span(DateTime from, DateTime to) {
      final out = <DateTime>[];
      for (
        var m = DateTime(from.year, from.month);
        !m.isAfter(DateTime(to.year, to.month));
        m = DateTime(m.year, m.month + 1)
      ) {
        out.add(m);
      }
      return out;
    }

    switch (_mode) {
      case _Mode.month:
        return [
          for (var i = 5; i >= 0; i--) DateTime(_month.year, _month.month - i),
        ];
      case _Mode.year:
        return [for (var m = 1; m <= 12; m++) DateTime(_year, m)];
      case _Mode.custom:
        final all = span(_custom!.start, _custom!.end);
        return all.length > 12 ? all.sublist(all.length - 12) : all;
      case _Mode.all:
        return [
          for (var i = 11; i >= 0; i--) DateTime(now.year, now.month - i),
        ];
    }
  }

  Future<void> _setMode(_Mode m) async {
    if (m == _Mode.custom && _custom == null) {
      final r = await _pickRange();
      if (r == null) return;
      setState(() {
        _custom = r;
        _mode = m;
      });
      return;
    }
    setState(() => _mode = m);
  }

  Future<DateTimeRange?> _pickRange() {
    final now = DateTime.now();
    return showDateRangePicker(
      context: context,
      firstDate: _first,
      lastDate: DateTime(now.year + 5),
      initialDateRange:
          _custom ??
          DateTimeRange(start: DateTime(now.year, now.month), end: dayOf(now)),
      helpText: 'Select date range',
    );
  }

  Future<void> _pickMonth() async {
    var year = _month.year;
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Row(
            children: [
              IconButton(
                onPressed: () => set(() => year--),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(child: Text('$year', textAlign: TextAlign.center)),
              IconButton(
                onPressed: () => set(() => year++),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          content: SizedBox(
            width: 300,
            child: GridView.count(
              shrinkWrap: true,
              crossAxisCount: 3,
              childAspectRatio: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (var m = 1; m <= 12; m++)
                  if (year == _month.year && m == _month.month)
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, DateTime(year, m)),
                      child: Text(DateFormat('MMM').format(DateTime(2000, m))),
                    )
                  else
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, DateTime(year, m)),
                      child: Text(DateFormat('MMM').format(DateTime(2000, m))),
                    ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _month = picked);
  }

  Future<void> _pickYear() async {
    final now = DateTime.now();
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Select year'),
        content: SizedBox(
          width: 300,
          height: 300,
          child: YearPicker(
            firstDate: _first,
            lastDate: DateTime(now.year + 5),
            selectedDate: DateTime(_year),
            onChanged: (d) => Navigator.pop(ctx, d.year),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (picked != null) setState(() => _year = picked);
  }

  Widget _selector(BuildContext context, DateRange range) {
    final style = Theme.of(context).textTheme.titleMedium;
    switch (_mode) {
      case _Mode.month:
      case _Mode.year:
        final isMonth = _mode == _Mode.month;
        return Row(
          children: [
            IconButton(
              onPressed: () => setState(() {
                if (isMonth) {
                  _month = DateTime(_month.year, _month.month - 1);
                } else {
                  _year--;
                }
              }),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton.icon(
                onPressed: isMonth ? _pickMonth : _pickYear,
                icon: const Icon(Icons.event, size: 18),
                label: Text(range.label, style: style),
              ),
            ),
            IconButton(
              onPressed: () => setState(() {
                if (isMonth) {
                  _month = DateTime(_month.year, _month.month + 1);
                } else {
                  _year++;
                }
              }),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        );
      case _Mode.custom:
        return Center(
          child: TextButton.icon(
            onPressed: () async {
              final r = await _pickRange();
              if (r != null) setState(() => _custom = r);
            },
            icon: const Icon(Icons.date_range, size: 18),
            label: Text(range.label, style: style),
          ),
        );
      case _Mode.all:
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(range.label, style: style),
          ),
        );
    }
  }

  static const _modeNames = {
    _Mode.month: 'Month',
    _Mode.year: 'Year',
    _Mode.custom: 'Custom',
    _Mode.all: 'All',
  };

  Widget _periodPill() => PopupMenuButton<_Mode>(
    key: const Key('period-pill'),
    tooltip: 'Period',
    initialValue: _mode,
    onSelected: _setMode,
    itemBuilder: (_) => [
      for (final e in _modeNames.entries)
        PopupMenuItem(value: e.key, child: Text(e.value)),
    ],
    child: Chip(
      shape: const StadiumBorder(),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_modeNames[_mode]!),
          const Icon(Icons.expand_more, size: 18),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final range = _range();
    final months = _trendMonths();
    return FutureBuilder<_Data>(
      future: _load(repo, range, months),
      builder: (context, snap) {
        final d = snap.data;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
          children: [
            Row(
              children: [
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Reports',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                _periodPill(),
              ],
            ),
            _selector(context, range),
            SegmentedButton<TxType>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                selectedBackgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainer,
                side: BorderSide.none,
              ),
              segments: const [
                ButtonSegment(value: TxType.expense, label: Text('Expenses')),
                ButtonSegment(value: TxType.income, label: Text('Income')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 8),
            if (d == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(48),
                  child: CircularProgressIndicator(),
                ),
              )
            else ...[
              _byCategory(context, d, repo),
              if (months.length > 1) _trend(context, d, months),
            ],
          ],
        );
      },
    );
  }

  Future<_Data> _load(Repo repo, DateRange r, List<DateTime> months) async {
    final txs = await repo.txBetween(r.from, r.to);
    final d = _Data();
    for (final t in txs) {
      if (t.type == TxType.income) d.income += t.amount;
      if (t.type == TxType.expense) d.expense += t.amount;
      if (t.type == _kind) {
        final k = t.categoryId ?? '_none';
        d.byCat[k] = (d.byCat[k] ?? 0) + t.amount;
        d.txByCat.putIfAbsent(k, () => []).add(t); // newest first
      }
    }
    if (months.length > 1) {
      final last = months.last;
      for (final t in await repo.txBetween(
        months.first,
        DateTime(last.year, last.month + 1),
      )) {
        // Respect a custom range's exact days inside the first/last month.
        if (_mode == _Mode.custom &&
            (t.date.isBefore(r.from) || !t.date.isBefore(r.to))) {
          continue;
        }
        final k = DateTime(t.date.year, t.date.month);
        d.trend.putIfAbsent(k, () => [0, 0]);
        if (t.type == TxType.expense) d.trend[k]![0] += t.amount;
        if (t.type == TxType.income) d.trend[k]![1] += t.amount;
      }
    }
    return d;
  }

  /// Total for the period, how it splits, then one bar per category.
  Widget _byCategory(BuildContext context, _Data d, Repo repo) {
    final cs = Theme.of(context).colorScheme;
    final total = d.byCat.values.fold<int>(0, (a, b) => a + b);
    final entries = d.byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    Color colorOf(String id) => Color(repo.category(id)?.color ?? 0xFF90A4AE);
    final spending = _kind == TxType.expense;
    final other = spending
        ? 'Income ${money(d.income, compact: true)}'
        : 'Spent ${money(d.expense, compact: true)}';
    final muted = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Column(
              key: const Key('cat-total'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(spending ? 'Total spent' : 'Total received', style: muted),
                BigMoney(total, color: cs.onSurface, size: 30),
              ],
            ),
            Text(
              '$other · Saved ${money(d.income - d.expense, compact: true)}',
              key: const Key('report-summary'),
              style: muted,
            ),
            const SizedBox(height: 10),
            if (total == 0)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: Text('No data for this period')),
              )
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  height: 10,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 2,
                    children: [
                      for (final e in entries)
                        Expanded(
                          // per mille; the floor keeps a tiny share visible
                          flex: (e.value * 1000 ~/ total).clamp(5, 1000),
                          child: ColoredBox(color: colorOf(e.key)),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              for (final e in entries)
                _CatRow(
                  key: Key('cat-row-${e.key}'),
                  category: repo.category(e.key),
                  amount: e.value,
                  share: e.value / total,
                  txs: d.txByCat[e.key] ?? const [],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _trend(BuildContext context, _Data d, List<DateTime> months) {
    var maxV = 1;
    for (final m in months) {
      final v = d.trend[m];
      if (v != null) {
        maxV = [maxV, v[0], v[1]].reduce((a, b) => a > b ? a : b);
      }
    }
    final cs = Theme.of(context).colorScheme;
    final dense = months.length > 8;
    final multiYear = months.first.year != months.last.year;
    final now = DateTime.now();
    // the month being looked at; otherwise today's, if the chart has it
    final current = _mode == _Mode.month
        ? _month
        : DateTime(now.year, now.month);
    Color shade(Color c, DateTime m) =>
        !months.contains(current) || m == current
        ? c
        : c.withValues(alpha: 0.45);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Monthly trend',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Icon(Icons.circle, size: 8, color: Colors.red.shade400),
                const Text(' Expense   ', style: TextStyle(fontSize: 12)),
                Icon(Icons.circle, size: 8, color: Colors.green.shade600),
                const Text(' Income', style: TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 120,
              child: BarChart(
                BarChartData(
                  maxY: maxV / 100 * 1.15,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: const AxisTitles(),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: multiYear ? 34 : 22,
                        getTitlesWidget: (v, _) {
                          final m = months[v.toInt()];
                          final label = multiYear && !dense
                              ? DateFormat("MMM\n''yy").format(m)
                              : DateFormat(dense ? 'MMMMM' : 'MMM').format(m);
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipItem: (g, gi, rod, ri) => BarTooltipItem(
                        '${DateFormat('MMM yyyy').format(months[g.x])}\n${money((rod.toY * 100).round(), compact: true)}',
                        const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ),
                  barGroups: [
                    for (var i = 0; i < months.length; i++)
                      BarChartGroupData(
                        x: i,
                        barsSpace: dense ? 2 : 4,
                        barRods: [
                          BarChartRodData(
                            toY: (d.trend[months[i]]?[0] ?? 0) / 100,
                            color: shade(Colors.red.shade400, months[i]),
                            width: dense ? 7 : 10,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          BarChartRodData(
                            toY: (d.trend[months[i]]?[1] ?? 0) / 100,
                            color: shade(Colors.green.shade600, months[i]),
                            width: dense ? 7 : 10,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Data {
  int income = 0, expense = 0;
  final Map<String, int> byCat = {};
  final Map<String, List<Tx>> txByCat = {}; // the entries behind each total
  final Map<DateTime, List<int>> trend = {}; // month -> [expense, income]
}

/// One category: tap to unfold the entries that make up its total.
class _CatRow extends StatefulWidget {
  final Category? category;
  final int amount;
  final double share;
  final List<Tx> txs; // newest first
  const _CatRow({
    super.key,
    required this.category,
    required this.amount,
    required this.share,
    required this.txs,
  });
  @override
  State<_CatRow> createState() => _CatRowState();
}

class _CatRowState extends State<_CatRow> {
  static const _shown = 15; // longer lists would bury the other categories
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = Color(widget.category?.color ?? 0xFF90A4AE);
    final quick = MediaQuery.disableAnimationsOf(context);
    final dur = quick ? Duration.zero : const Duration(milliseconds: 260);
    final name = widget.category?.name ?? 'Uncategorized';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: '$name, ${money(widget.amount)}',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  IconBox(widget.category?.iconData ?? Icons.category, color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              money(widget.amount),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                fontFeatures: kTabularFigures,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: LinearProgressIndicator(
                                value: widget.share,
                                minHeight: 5,
                                borderRadius: BorderRadius.circular(9),
                                color: color,
                                backgroundColor: cs.outlineVariant,
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '${(widget.share * 100).toStringAsFixed(0)}%',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: kTabularFigures,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: dur,
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.expand_more,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: dur,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? _Entries(txs: widget.txs, color: color, limit: _shown)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// The unfolded panel: a soft wash of the category colour, one line per entry.
class _Entries extends StatelessWidget {
  final List<Tx> txs;
  final Color color;
  final int limit;
  const _Entries({required this.txs, required this.color, required this.limit});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final repo = context.read<Repo>();
    final year = DateTime.now().year;
    final shown = txs.take(limit).toList();
    return Container(
      key: const Key('cat-entries'),
      margin: const EdgeInsets.fromLTRB(
        46,
        2,
        0,
        8,
      ), // under the name, not the icon
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.12 : 0.10),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) Divider(height: 1, color: cs.outlineVariant),
            _entry(context, shown[i], repo, year),
          ],
          if (txs.length > limit)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2),
              child: Text(
                'Latest $limit of ${txs.length}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  Widget _entry(BuildContext context, Tx t, Repo repo, int year) {
    final cs = Theme.of(context).colorScheme;
    final title = t.note.trim().isEmpty ? 'No note' : t.note.trim();
    final account = repo.account(t.accountId)?.name ?? '';
    final date = DateFormat(t.date.year == year ? 'd MMM' : 'd MMM yy');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(
              date.format(t.date),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
                if (account.isNotEmpty)
                  Text(
                    account,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            money(t.amount),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              fontFeatures: kTabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}
