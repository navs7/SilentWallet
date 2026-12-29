import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/repo.dart';
import '../theme.dart';
import '../util.dart';
import 'app_dropdown.dart';
import 'motion.dart';
import 'widgets.dart';

enum _Bulk { resume, pause, onFirst, onDueDate, delete }

class RecurringScreen extends StatefulWidget {
  const RecurringScreen({super.key});

  @override
  State<RecurringScreen> createState() => _RecurringScreenState();
}

class _RecurringScreenState extends State<RecurringScreen> {
  Set<String>? _picked; // ids ticked for a bulk change; null: not selecting

  void _toggle(String id) =>
      setState(() => _picked!.remove(id) || _picked!.add(id));

  Future<void> _apply(_Bulk action) async {
    final repo = context.read<Repo>();
    final rules = [
      for (final r in repo.recurring)
        if (_picked!.contains(r.id)) r,
    ];
    if (action == _Bulk.delete) {
      final ok = await confirm(
        context,
        rules.length == 1 ? 'Delete 1 rule?' : 'Delete ${rules.length} rules?',
        'Entries already added stay in your transactions.',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _picked = null);
    var skipped = 0;
    for (final r in rules) {
      switch (action) {
        case _Bulk.delete:
          await repo.deleteRecurring(r.id);
          continue;
        case _Bulk.resume:
          if (r.active) continue;
          // as in the editor: the dates missed while paused are not added
          r.nextDue = scheduleOnSave(
            r,
            start: dayOf(r.nextDue),
            frequency: r.frequency,
            active: true,
            today: dayOf(DateTime.now()),
          ).nextDue;
          r.active = true;
        case _Bulk.pause:
          r.active = false;
        case _Bulk.onFirst:
          if (r.type != TxType.expense || r.frequency != Frequency.monthly) {
            skipped++;
            continue;
          }
          r.onFirst = true;
        case _Bulk.onDueDate:
          r.onFirst = false;
      }
      await repo.saveRecurring(r);
    }
    await repo.processRecurring();
    if (skipped > 0 && mounted) {
      toast(context, 'Only monthly expenses can be added on the 1st.');
    }
  }

  PopupMenuItem<_Bulk> _item(
    _Bulk value,
    IconData icon,
    String label, [
    Color? color,
  ]) => PopupMenuItem(
    value: value,
    child: Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: color)),
      ],
    ),
  );

  PreferredSizeWidget _appBar(Repo repo) {
    final picked = _picked;
    if (picked == null) {
      return AppBar(
        title: const Text('Recurring'),
        actions: [
          if (repo.recurring.isNotEmpty)
            PopupMenuButton<bool>(
              key: const Key('rules-menu'),
              onSelected: (_) => setState(() => _picked = {}),
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('Bulk update')),
              ],
            ),
        ],
      );
    }
    final all = picked.length == repo.recurring.length;
    final error = Theme.of(context).colorScheme.error;
    return AppBar(
      leading: IconButton(
        tooltip: 'Cancel',
        icon: const Icon(Icons.close),
        onPressed: () => setState(() => _picked = null),
      ),
      title: Text('${picked.length} selected'),
      actions: [
        IconButton(
          key: const Key('select-all'),
          tooltip: all ? 'Clear selection' : 'Select all',
          icon: Icon(all ? Icons.deselect : Icons.select_all),
          onPressed: () => setState(
            () => _picked = all ? {} : {for (final r in repo.recurring) r.id},
          ),
        ),
        PopupMenuButton<_Bulk>(
          key: const Key('bulk-menu'),
          enabled: picked.isNotEmpty,
          onSelected: _apply,
          itemBuilder: (_) => [
            _item(_Bulk.resume, Icons.play_arrow, 'Make active'),
            _item(_Bulk.pause, Icons.pause, 'Pause'),
            const PopupMenuDivider(),
            _item(_Bulk.onFirst, Icons.event_available, 'Add on the 1st'),
            _item(_Bulk.onDueDate, Icons.event, 'Add on due date'),
            const PopupMenuDivider(),
            _item(_Bulk.delete, Icons.delete_outline, 'Delete rule', error),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final selecting = _picked != null;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _picked = null);
      },
      child: Scaffold(
        appBar: _appBar(repo),
        floatingActionButton: selecting
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _edit(context, null),
                icon: const Icon(Icons.add),
                label: const Text('New rule'),
              ),
        body: repo.recurring.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Rent, subscriptions, salary… add a rule and Silent Wallet records it automatically on each due date.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.only(top: 4, bottom: 96),
                children: [
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (n, r) in repo.recurring.indexed)
                          // keyed: a folded row is not handed to the next rule
                          Column(
                            key: ValueKey(r.id),
                            children: [
                              if (n > 0) const Divider(height: 1),
                              SwipeToDelete(
                                enabled: !selecting,
                                ask: () => confirm(
                                  context,
                                  'Delete 1 rule?',
                                  'Entries already added stay in your transactions.',
                                ),
                                onDelete: () => repo.deleteRecurring(r.id),
                                child: _tile(context, repo, r),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  /// Looks like a transaction row: only income is coloured.
  Widget _tile(BuildContext context, Repo repo, Recurring r) {
    final cat = repo.category(r.categoryId);
    final income = r.type == TxType.income;
    final picked = _picked;
    return ListTile(
      key: Key('rule-${r.id}'),
      selected: picked?.contains(r.id) ?? false,
      leading: picked != null
          ? Checkbox(
              value: picked.contains(r.id),
              onChanged: (_) => _toggle(r.id),
            )
          : IconBox(
              cat?.iconData ?? Icons.repeat,
              Color(cat?.color ?? 0xFF90A4AE),
            ),
      title: Text(r.title),
      subtitle: Text(
        '${toBeginningOfSentenceCase(r.frequency.name)} • ${r.active ? 'next ${DateFormat('d MMM yyyy').format(r.nextDue)}' : 'paused'}'
        '${r.onFirst ? ' • added on the 1st' : ''}',
      ),
      trailing: Text(
        '${income ? '+' : ''}${money(r.amount, compact: true)}',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          fontFeatures: kTabularFigures,
          color: income
              ? AppColors.of(context).income
              : Theme.of(context).colorScheme.onSurface,
        ),
      ),
      onTap: () => picked != null ? _toggle(r.id) : _edit(context, r),
    );
  }

  Future<void> _edit(BuildContext context, Recurring? r) async {
    final repo = context.read<Repo>();
    if (repo.accounts.where((a) => !a.archived).isEmpty) {
      toast(context, 'Create an account first.');
      return;
    }
    final title = TextEditingController(text: r?.title ?? '');
    final amount = TextEditingController(
      text: r == null ? '' : (r.amount / 100).toStringAsFixed(2),
    );
    var type = r?.type ?? TxType.expense;
    var freq = r?.frequency ?? Frequency.monthly;
    var accountId =
        r?.accountId ?? repo.accounts.firstWhere((a) => !a.archived).id;
    String? categoryId = r?.categoryId;
    var start = r?.nextDue ?? dayOf(DateTime.now());
    DateTime? end = r?.endDate;
    var active = r?.active ?? true;
    var onFirst = r?.onFirst ?? false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final cats = repo.categories.where((c) => c.kind == type).toList();
          if (categoryId != null && !cats.any((c) => c.id == categoryId)) {
            categoryId = null;
          }
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  r == null ? 'New recurring rule' : 'Edit rule',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                SegmentedButton<TxType>(
                  segments: const [
                    ButtonSegment(
                      value: TxType.expense,
                      label: Text('Expense'),
                    ),
                    ButtonSegment(value: TxType.income, label: Text('Income')),
                  ],
                  selected: {type},
                  onSelectionChanged: (s) => set(() => type = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: title,
                  decoration: fieldDecoration(ctx, 'Title (e.g. Rent)'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: fieldDecoration(ctx, 'Amount', prefixText: '₹ '),
                ),
                const SizedBox(height: 12),
                AppDropdown<Frequency>(
                  label: 'Repeats',
                  value: freq,
                  options: [
                    for (final f in Frequency.values)
                      AppOption(
                        f,
                        toBeginningOfSentenceCase(f.name)!,
                        switch (f) {
                          Frequency.daily => Icons.today,
                          Frequency.weekly => Icons.view_week,
                          Frequency.monthly => Icons.calendar_month,
                          Frequency.yearly => Icons.event_repeat,
                        },
                      ),
                  ],
                  onChanged: (v) => set(() => freq = v),
                ),
                if (type == TxType.expense && freq == Frequency.monthly)
                  SwitchListTile(
                    key: const Key('on-first'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Add on the 1st of the month'),
                    subtitle: const Text('The entry keeps its own due date'),
                    value: onFirst,
                    onChanged: (v) => set(() => onFirst = v),
                  ),
                const SizedBox(height: 12),
                AppDropdown<String>(
                  label: 'Account',
                  value: accountId,
                  options: [
                    for (final a in repo.accounts.where(
                      (a) => !a.archived || a.id == accountId,
                    ))
                      AppOption(
                        a.id,
                        a.name,
                        accountTypes[a.type] ?? Icons.account_balance_wallet,
                      ),
                  ],
                  onChanged: (v) => set(() => accountId = v),
                ),
                const SizedBox(height: 12),
                AppDropdown<String?>(
                  key: ValueKey('cat-${type.name}'),
                  label: 'Category',
                  value: categoryId,
                  options: [
                    const AppOption(null, 'None', Icons.block),
                    for (final c in cats)
                      AppOption(c.id, c.name, c.iconData, Color(c.color)),
                  ],
                  onChanged: (v) => set(() => categoryId = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event),
                  title: Text(
                    'Next due: ${DateFormat('d MMM yyyy').format(start)}',
                  ),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: start,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (d != null) set(() => start = d);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_busy),
                  title: Text(
                    end == null
                        ? 'No end date'
                        : 'Ends ${DateFormat('d MMM yyyy').format(end!)}',
                  ),
                  trailing: end == null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => set(() => end = null),
                        ),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: end ?? start,
                      firstDate: start,
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (d != null) set(() => end = d);
                  },
                ),
                if (r != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    value: active,
                    onChanged: (v) => set(() => active = v),
                  ),
                Row(
                  children: [
                    if (r != null)
                      TextButton(
                        onPressed: () async {
                          await repo.deleteRecurring(r.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: const Text('Delete rule'),
                      ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () async {
                        final amt = parseAmount(amount.text);
                        if (title.text.trim().isEmpty || amt == null) return;
                        final when = scheduleOnSave(
                          r,
                          start: dayOf(start),
                          frequency: freq,
                          active: active,
                          today: dayOf(DateTime.now()),
                        );
                        await repo.saveRecurring(
                          Recurring(
                            id: r?.id ?? newId(),
                            title: title.text.trim(),
                            type: type,
                            amount: amt,
                            accountId: accountId,
                            categoryId: categoryId,
                            frequency: freq,
                            nextDue: when.nextDue,
                            anchorDay: when.anchorDay,
                            endDate: end,
                            active: active,
                            onFirst:
                                onFirst &&
                                type == TxType.expense &&
                                freq == Frequency.monthly,
                          ),
                        );
                        await repo.processRecurring();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
