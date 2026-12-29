import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/repo.dart';
import '../theme.dart';
import '../util.dart';
import 'categories_screen.dart';
import 'recurring_screen.dart';
import 'app_dropdown.dart';
import 'motion.dart';
import 'widgets.dart';

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});
  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  // Sums are read once per change, not on every rebuild.
  Future<Map<String, int>>? _balances;
  int _seen = -1;

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    if (_seen != repo.version) {
      _seen = repo.version;
      _balances = repo.balances();
    }
    return FutureBuilder<Map<String, int>>(
      future: _balances,
      builder: (context, snap) {
        final bal = snap.data ?? const {};
        final total = repo.accounts
            .where((a) => !a.archived)
            .fold<int>(0, (s, a) => s + (bal[a.id] ?? 0));
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Text(
                'Accounts',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            _BalanceHero(
              total: total,
              accounts: [
                for (final a in repo.accounts)
                  if (!a.archived && (bal[a.id] ?? 0) > 0) (a.name, bal[a.id]!),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Your accounts',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('add-account'),
                    onPressed: () => showAccountEditor(context, null),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (n, a) in repo.accounts.indexed)
                    // keyed: an open row stays with its account
                    Column(
                      key: ValueKey(a.id),
                      children: [
                        if (n > 0) const Divider(height: 1),
                        _AccountRow(
                          account: a,
                          balance: bal[a.id] ?? a.openingBalance,
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                key: const Key('recurring-row'),
                leading: IconBox(
                  Icons.repeat,
                  Theme.of(context).colorScheme.primary,
                ),
                title: const Text('Recurring expenses'),
                subtitle: const Text('Rent, subscriptions, salary'),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RecurringScreen()),
                ),
              ),
            ),
            const CategoriesSection(),
          ],
        );
      },
    );
  }
}

/// One account: tap to unfold its transactions, ⋮ to edit or delete.
class _AccountRow extends StatefulWidget {
  final Account account;
  final int balance;
  const _AccountRow({required this.account, required this.balance});
  @override
  State<_AccountRow> createState() => _AccountRowState();
}

class _AccountRowState extends State<_AccountRow> {
  static const _shown = 50; // the rest are on Transactions
  bool _open = false;
  // read only while open, and again after a change
  Future<List<Tx>>? _txs;
  int _seen = -1;

  void _toggle() => setState(() => _open = !_open);

  Widget _entries(Repo repo, Color color) {
    if (_seen != repo.version) {
      _seen = repo.version;
      _txs = repo.txBetween(
        DateTime(1900),
        DateTime(2200),
        accountId: widget.account.id,
      );
    }
    return FutureBuilder<List<Tx>>(
      future: _txs,
      builder: (context, snap) {
        final txs = snap.data;
        if (txs == null) return const SizedBox(width: double.infinity);
        if (txs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text('No transactions yet.'),
          );
        }
        return ScrollingEntries(txs: txs, color: color, limit: _shown);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<Repo>();
    final color = Theme.of(context).colorScheme.primary;
    final a = widget.account;
    final dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    return Column(
      key: Key('account-${a.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwipeToDelete(
          ask: () async {
            if (!await _askDelete(context, a)) return false;
            if (await repo.accountInUse(a.id)) {
              if (context.mounted) toast(context, _inUse);
              return false;
            }
            if (mounted) setState(() => _open = false);
            return true;
          },
          onDelete: () => repo.deleteAccount(a.id),
          child: ListTile(
            onTap: _toggle,
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            horizontalTitleGap: 12,
            leading: IconBox(accountTypes[a.type] ?? Icons.folder, color),
            // large text: the balance drops to its own line, never squeezed
            title: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: a.name + (a.archived ? ' (archived)' : ''),
                      ),
                      if (a.isDefault)
                        const WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.star,
                              size: 16,
                              color: Colors.amber,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // shrinks rather than breaking a number across lines
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    money(widget.balance),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Text(a.isDefault ? '${a.type} · Default' : a.type),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('expand-${a.id}'),
                  tooltip: _open ? 'Hide transactions' : 'Show transactions',
                  visualDensity: VisualDensity.compact,
                  onPressed: _toggle,
                  icon: AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: dur,
                    curve: Curves.easeOutCubic,
                    child: const Icon(Icons.expand_more),
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('menu-${a.id}'),
                  tooltip: 'Account options',
                  onSelected: (v) => v == 'edit'
                      ? showAccountEditor(context, a)
                      : _deleteAccount(context, a),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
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
              ? _entries(repo, color)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

const _inUse = 'Account has transactions — archive it instead.';

Future<bool> _askDelete(BuildContext context, Account a) =>
    confirm(context, 'Delete account?', '"${a.name}" is removed.');

/// Asks first. False if the user cancelled.
Future<bool> _deleteAccount(BuildContext context, Account a) async {
  final repo = context.read<Repo>();
  if (!await _askDelete(context, a)) return false;
  if (!await repo.deleteAccount(a.id) && context.mounted) {
    toast(context, _inUse);
  }
  return true;
}

/// Total balance, and how it splits across the accounts that hold money.
class _BalanceHero extends StatelessWidget {
  final int total;
  final List<(String, int)> accounts; // positive balances only
  const _BalanceHero({required this.total, required this.accounts});

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.of(context).accent;
    final held = accounts.fold<int>(0, (s, a) => s + a.$2);
    Color shade(int i) => accent.withValues(alpha: 1 - (i % 4) * 0.22);
    return HeroCard(
      children: [
        const Text(
          'Total balance',
          style: TextStyle(fontSize: 13, color: Colors.white70),
        ),
        RollingMoney(total, color: Colors.white),
        if (held > 0) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: SizedBox(
              height: 8,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  for (final (i, a) in accounts.indexed)
                    Expanded(
                      flex: (a.$2 * 1000 ~/ held).clamp(5, 1000),
                      child: ColoredBox(color: shade(i)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              for (final (i, a) in accounts.indexed)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: shade(i)),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${a.$1} ${(a.$2 * 100 / held).round()}%',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

Future<void> showAccountEditor(BuildContext context, Account? existing) async {
  final repo = context.read<Repo>();
  final name = TextEditingController(text: existing?.name ?? '');
  final opening = TextEditingController(
    text: existing == null
        ? ''
        : (existing.openingBalance / 100).toStringAsFixed(2),
  );
  var type = existing?.type ?? 'Bank';
  var archived = existing?.archived ?? false;
  var isDefault = existing?.isDefault ?? false;
  String? openingError;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SingleChildScrollView(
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
              existing == null ? 'New account' : 'Edit account',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: fieldDecoration(ctx, 'Name'),
              autofocus: true,
            ),
            const SizedBox(height: 12),
            AppDropdown<String>(
              label: 'Type',
              value: type,
              options: [
                for (final e in accountTypes.entries)
                  AppOption(e.key, e.key, e.value),
              ],
              onChanged: (v) => set(() => type = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: opening,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: fieldDecoration(
                ctx,
                'Opening balance',
                prefixText: '₹ ',
                errorText: openingError,
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Default account'),
              subtitle: const Text('Pre-selected when adding a transaction'),
              value: isDefault && !archived,
              onChanged: archived ? null : (v) => set(() => isDefault = v),
            ),
            if (existing != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Archived (hide from new entries)'),
                value: archived,
                onChanged: (v) => set(() {
                  archived = v;
                  if (v) isDefault = false;
                }),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (existing != null)
                  TextButton(
                    onPressed: () async {
                      final asked = await _deleteAccount(context, existing);
                      if (asked && ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('Delete'),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: () async {
                    final n = name.text.trim();
                    if (n.isEmpty) return;
                    final ob = parseBalance(opening.text);
                    if (ob == null) {
                      // shown on the field: a toast would hide behind the sheet
                      set(() => openingError = 'Enter a valid amount.');
                      return;
                    }
                    await repo.saveAccount(
                      Account(
                        id: existing?.id ?? newId(),
                        name: n,
                        type: type,
                        openingBalance: ob,
                        archived: archived,
                        isDefault: isDefault && !archived,
                      ),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
