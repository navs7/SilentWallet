import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/repo.dart';
import '../services/settings.dart';
import 'accounts_screen.dart';
import 'back_guard.dart';
import 'budgets_screen.dart';
import 'more_screen.dart';
import 'reports_screen.dart';
import 'tx_edit.dart';
import 'tx_list.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  final _searchOpen = ValueNotifier<bool>(false);
  // One controller per tab: each tab's lists use it as their primary scroll
  // view, so a tap on the tab can send that tab back to the top.
  final _scrolls = List.generate(5, (_) => ScrollController());
  late final List<Widget> _pages = [
    TxListScreen(searchOpen: _searchOpen),
    const BudgetsScreen(),
    const ReportsScreen(),
    const AccountsScreen(),
    const MoreScreen(),
  ];

  void _toTop(int i) {
    // Nested lists share the controller, so scroll every attached position.
    for (final pos in _scrolls[i].positions) {
      if (pos.pixels > 0) {
        pos.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    for (final c in _scrolls) {
      c.dispose();
    }
    _searchOpen.dispose();
    super.dispose();
  }

  /// Back gesture: close the search box, else return to Transactions, else
  /// (handled by BackGuard) press twice to exit.
  bool _onBack() {
    if (_searchOpen.value) {
      _searchOpen.value = false;
      return true;
    }
    if (_tab != 0) {
      setState(() => _tab = 0);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final backupDue = context.watch<Settings>().backupDue(
      context.watch<Repo>().hasData,
    );
    return BackGuard(
      onBack: _onBack,
      child: Scaffold(
        body: SafeArea(
          child: IndexedStack(
            index: _tab,
            children: [
              for (var i = 0; i < _pages.length; i++)
                // off for hidden tabs, so their numbers roll again when opened
                TickerMode(
                  enabled: i == _tab,
                  child: PrimaryScrollController(
                    controller: _scrolls[i],
                    child: _pages[i],
                  ),
                ),
            ],
          ),
        ),
        // only Transactions and Reports: other tabs have their own Add
        floatingActionButton: _tab == 0 || _tab == 2
            ? FloatingActionButton(
                tooltip: 'Add transaction',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TxEditScreen()),
                ),
                child: const Icon(Icons.add),
              )
            : null,
        bottomNavigationBar: PillNavBar(
          selectedIndex: _tab,
          onSelected: (i) {
            // Tapping Transactions always shows the transaction list, even
            // if a search was open.
            if (i == 0) _searchOpen.value = false;
            setState(() => _tab = i);
            _toTop(i);
          },
          items: [
            const PillNavItem(Icons.receipt_long, 'Transactions'),
            const PillNavItem(Icons.savings, 'Budgets'),
            const PillNavItem(Icons.pie_chart, 'Reports'),
            const PillNavItem(Icons.account_balance_wallet, 'Accounts'),
            PillNavItem(Icons.more_horiz, 'More', badge: backupDue),
          ],
        ),
      ),
    );
  }
}

class PillNavItem {
  final IconData icon;
  final String label;
  final bool badge;
  const PillNavItem(this.icon, this.label, {this.badge = false});
}

/// Bottom tabs with one pill that glides to the selected tab.
class PillNavBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<PillNavItem> items;
  const PillNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
  });

  static const _pillW = 64.0, _pillH = 32.0, _top = 8.0, _height = 64.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final slot = 1 / items.length;
    return Material(
      color: cs.surfaceContainer,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth * slot;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutBack,
                    left: selectedIndex * w + (w - _pillW) / 2,
                    top: _top,
                    width: _pillW,
                    height: _pillH,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(_pillH / 2),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _PillTab(
                            item: items[i],
                            selected: i == selectedIndex,
                            onTap: () => onSelected(i),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PillTab extends StatelessWidget {
  final PillNavItem item;
  final bool selected;
  final VoidCallback onTap;
  const _PillTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = selected ? cs.primary : cs.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.rectangle,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          children: [
            const SizedBox(height: PillNavBar._top),
            SizedBox(
              height: PillNavBar._pillH,
              child: Center(
                child: Badge(
                  isLabelVisible: item.badge,
                  child: Icon(item.icon, color: color, size: 24),
                ),
              ),
            ),
            const SizedBox(height: 4),
            // five tabs are narrow: large system text shrinks, never clips
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  item.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
