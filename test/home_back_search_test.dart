import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/core/repo.dart';
import 'package:silentwallet/screens/back_guard.dart';
import 'package:silentwallet/screens/home.dart';
import 'package:silentwallet/screens/tx_edit.dart';
import 'package:silentwallet/screens/tx_list.dart';
import 'package:silentwallet/screens/widgets.dart';
import 'package:silentwallet/services/lock.dart';
import 'package:silentwallet/services/settings.dart';
import 'package:silentwallet/theme.dart';
import 'package:silentwallet/util.dart';

import 'test_support.dart';

/// Records the app-exit request instead of really closing the test.
class _Exit {
  int calls = 0;
}

Future<_Exit> _mockSystemExit(WidgetTester t) async {
  final exit = _Exit();
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'SystemNavigator.pop') exit.calls++;
      return null;
    },
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return exit;
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

int _tab(WidgetTester t) =>
    t.widget<PillNavBar>(find.byType(PillNavBar)).selectedIndex;

/// Moves the limit slider to [paise].
void _slide(WidgetTester t, int paise) => t
    .widget<Slider>(find.byKey(const Key('budget-amount')))
    .onChanged!(paise.toDouble());

/// Picks [item] from a budget's 3-dot menu.
Future<void> _menu(WidgetTester t, String id, String item) async {
  await t.tap(find.byKey(Key('menu-$id')));
  await t.pumpAndSettle();
  await t.tap(find.text(item));
  await t.pumpAndSettle();
}

Future<FakeRepo> _pumpHome(WidgetTester t, {List<Tx> txs = const []}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = await Settings.load();
  final repo = FakeRepo(txs: txs)
    ..accounts = sampleAccounts()
    ..categories = sampleCategories()
    ..hasData = txs.isNotEmpty;
  t.view.devicePixelRatio = 1.0;
  t.view.physicalSize = const Size(393, 851);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<Settings>.value(value: settings),
        ChangeNotifierProvider<Repo>.value(value: repo),
        ChangeNotifierProvider<LockController>.value(
          value: LockController(settings),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: compactText,
        home: const HomeScreen(),
      ),
    ),
  );
  await t.pumpAndSettle();
  return repo;
}

void main() {
  final now = DateTime.now();
  final thisMonth = DateTime(now.year, now.month, 5);
  final longAgo = DateTime(now.year - 1, 3, 12);

  group('motion', () {
    final txs = [
      sampleTx('1', thisMonth, note: 'Coffee', paise: 12000),
      sampleTx('2', thisMonth, note: 'Bus', paise: 3000),
      sampleTx(
        '3',
        DateTime(now.year, now.month, 4),
        note: 'Rent',
        paise: 50000,
      ),
    ];
    Finder row(String id) => find.byKey(Key('tx-row-$id'));
    double shown(WidgetTester t, String id) => t
        .widgetList<FadeTransition>(
          find.ancestor(of: row(id), matching: find.byType(FadeTransition)),
        )
        .fold(1.0, (o, f) => o * f.opacity.value);
    Finder inHero(String text) => find.descendant(
      of: find.byKey(const Key('month-hero')),
      matching: find.text(text),
    );
    Future<void> frames(WidgetTester t, int ms) async {
      for (var i = 0; i < ms ~/ 20; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> swipe(WidgetTester t, String id) async {
      await t.drag(row(id), const Offset(-320, 0));
      await t.pumpAndSettle();
    }

    testWidgets('rows cascade in on a new month, not after a save', (t) async {
      final repo = await _pumpHome(t, txs: txs);
      await t.tap(find.byIcon(Icons.chevron_left));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.chevron_right));
      await frames(t, 100);
      expect(shown(t, '1'), greaterThan(shown(t, '3')));
      expect(shown(t, '3'), lessThan(1));
      await t.pumpAndSettle();
      expect(shown(t, '3'), 1);
      await repo.saveTx(sampleTx('4', thisMonth, note: 'Tea', paise: 1000));
      await t.pump();
      await t.pump();
      expect(shown(t, '4'), 1);
    });

    testWidgets('swipe asks first; Delete folds the row away', (t) async {
      final repo = await _pumpHome(t, txs: txs);
      await swipe(t, '1');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(row('1'), findsOneWidget);
      expect(repo.txs, hasLength(3));
      for (final id in ['1', '3']) {
        // the second is the only entry of its day
        await swipe(t, id);
        await t.tap(find.widgetWithText(FilledButton, 'Delete'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(row(id), findsNothing);
      }
      expect(repo.txs.single.id, '2');
      expect(inHero('₹30.00'), findsOneWidget);
    });

    testWidgets('a swiped entry that is restored is an ordinary row', (
      t,
    ) async {
      final repo = await _pumpHome(t, txs: txs);
      await swipe(t, '1');
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      await repo.saveTx(txs.first);
      await t.pumpAndSettle();
      await t.tap(row('1'));
      await t.pumpAndSettle();
      expect(find.byType(TxEditScreen), findsOneWidget);
    });

    testWidgets('behind the lock nothing plays; it starts on unlock', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      final lock = t.element(find.byType(HomeScreen)).read<LockController>();
      lock.locked = true;
      await t.tap(find.byIcon(Icons.chevron_left));
      await t.pumpAndSettle();
      expect(
        find.text('No transactions this month.\nTap + to record one.'),
        findsNothing,
      );
      expect(row('1'), findsOneWidget); // the new month is not read yet
      lock.locked = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      lock.notifyListeners();
      await t.pumpAndSettle();
      expect(row('1'), findsNothing);
    });

    testWidgets('with animations off everything is immediate', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final repo = await _pumpHome(t, txs: txs);
      await t.tap(find.byIcon(Icons.chevron_left));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.chevron_right));
      await t.pump();
      await t.pump();
      expect(shown(t, '3'), 1);
      await swipe(t, '1');
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      expect(row('1'), findsNothing);
      expect(inHero('₹530.00'), findsOneWidget);
      await t.tap(find.byType(FloatingActionButton));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('pad-5')));
      await t.tap(find.byKey(const Key('pad-done')));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(TxEditScreen), findsNothing);
      expect(repo.saved, hasLength(1));
    });

    testWidgets('a delete from the edit screen folds on return', (t) async {
      await _pumpHome(t, txs: txs);
      await t.tap(row('1'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('delete-button')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await frames(t, 400);
      expect(row('1'), findsOneWidget); // still folding
      await t.pumpAndSettle();
      expect(row('1'), findsNothing);
    });

    testWidgets('the top card rolls after a change, then reads as text', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      final repo = await _pumpHome(t, txs: txs);
      expect(inHero('₹650.00'), findsOneWidget);
      await repo.saveTx(sampleTx('4', thisMonth, paise: 1000));
      await t.pump();
      await t.pump();
      await frames(t, 300);
      expect(inHero('₹660.00'), findsNothing); // mid-roll
      expect(find.bySemanticsLabel(RegExp('₹660.00')), findsOneWidget);
      await t.pumpAndSettle();
      expect(inHero('₹660.00'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('Save shows a tick; back meanwhile keeps Home', (t) async {
      final repo = await _pumpHome(t);
      Future<void> save() async {
        await t.tap(find.byType(FloatingActionButton));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('pad-5')));
        await t.tap(find.byKey(const Key('pad-done')));
        await t.pumpAndSettle();
        await t.tap(find.text('Save'));
      }

      await save();
      await frames(t, 1100);
      expect(find.byKey(const Key('saved-tick')), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.byType(TxEditScreen), findsNothing);
      await save();
      await t.pump(const Duration(milliseconds: 100));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(repo.saved, hasLength(2));
    });

    testWidgets('a failed save can be retried, storing one entry', (t) async {
      final repo = await _pumpHome(t);
      repo.failNext = true;
      await t.tap(find.byType(FloatingActionButton));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('pad-5')));
      await t.tap(find.byKey(const Key('pad-done')));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.byType(TxEditScreen), findsOneWidget);
      // the error message covers Save until it goes
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.byType(TxEditScreen), findsNothing);
      expect(repo.txs, hasLength(1));
    });

    testWidgets('a failed swipe delete brings the row back', (t) async {
      final repo = await _pumpHome(t, txs: txs);
      repo.failNext = true;
      await swipe(t, '1');
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      expect(row('1'), findsOneWidget);
      expect(shown(t, '1'), 1);
      expect(repo.txs, hasLength(3));
    });

    Future<void> drag(WidgetTester t, Finder f, [double dx = -320]) async {
      await t.drag(f, Offset(dx, 0));
      await t.pumpAndSettle();
    }

    Future<void> confirmDelete(WidgetTester t) async {
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
    }

    testWidgets('a short drag springs back without asking', (t) async {
      await _pumpHome(t, txs: txs);
      final at = t.getTopLeft(row('1'));
      await drag(t, row('1'), -60);
      expect(find.text('Delete transaction?'), findsNothing);
      expect(t.getTopLeft(row('1')), at);
    });

    testWidgets('accounts swipe away unless in use', (t) async {
      final repo = await _pumpHome(t, txs: txs);
      await t.tap(find.byIcon(Icons.account_balance_wallet).last);
      await t.pumpAndSettle();
      await drag(t, find.byKey(const Key('account-a1'))); // holds entries
      await confirmDelete(t);
      expect(repo.accounts, hasLength(2));
      expect(find.byKey(const Key('account-a1')), findsOneWidget);
      await drag(t, find.byKey(const Key('account-a2')));
      await confirmDelete(t);
      expect(repo.accounts, hasLength(1));
      expect(find.byKey(const Key('account-a2')), findsNothing);
    });

    testWidgets('a budget and a recurring rule swipe away', (t) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'b1', note: 'tea', amount: 10000));
      await repo.saveBudget(Budget(id: 'b2', note: 'bus', amount: 20000));
      await repo.saveRecurring(
        Recurring(
          id: 'r1',
          title: 'Rent',
          type: TxType.expense,
          amount: 100,
          accountId: 'a1',
          frequency: Frequency.monthly,
          nextDue: DateTime(now.year + 1),
          anchorDay: 1,
        ),
      );
      await t.tap(find.byIcon(Icons.savings).last);
      await t.pumpAndSettle();
      final next = find.byKey(const Key('budget-b2'));
      await drag(t, find.byKey(const Key('budget-b1')));
      await confirmDelete(t);
      // the next row did not inherit the swiped state
      expect(repo.budgets.single.id, 'b2');
      expect(t.getTopLeft(next).dx, greaterThanOrEqualTo(0));
      await drag(t, next);
      await confirmDelete(t);
      expect(repo.budgets, isEmpty);
      await t.tap(find.byIcon(Icons.account_balance_wallet).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('recurring-row')));
      await t.pumpAndSettle();
      await drag(t, find.byKey(const Key('rule-r1')));
      await confirmDelete(t);
      expect(repo.recurring, isEmpty);
    });

    testWidgets('a failed budget delete brings the folded row back', (t) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'b1', note: 'tea', amount: 10000));
      await t.tap(find.byIcon(Icons.savings).last);
      await t.pumpAndSettle();
      final budget = find.byKey(const Key('budget-b1'));
      final height = t.getSize(budget).height;
      repo.failNext = true;
      await drag(t, budget);
      await confirmDelete(t);
      expect(repo.budgets, hasLength(1));
      expect(t.getSize(budget).height, height);
      expect(find.text('Could not delete.'), findsOneWidget);
    });

    testWidgets('the account sheet scrolls above the keyboard', (t) async {
      await _pumpHome(t);
      await t.tap(find.byIcon(Icons.account_balance_wallet).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menu-a1')));
      await t.pumpAndSettle();
      await t.tap(find.text('Edit').last);
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(360, 640);
      t.view.viewInsets = const FakeViewPadding(bottom: 290);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Save'));
      await t.pumpAndSettle();
      expect(t.getRect(find.text('Save')).bottom, lessThan(640 - 290));
    });

    testWidgets('totals roll again each time their tab is opened', (t) async {
      await _pumpHome(t, txs: txs);
      Finder stat(String s) => inHero(s);
      expect(stat('₹650.00'), findsOneWidget);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.receipt_long).last);
      await frames(t, 100);
      expect(stat('₹650.00'), findsNothing); // rolling
      await t.pumpAndSettle();
      expect(stat('₹650.00'), findsOneWidget);
    });

    testWidgets('a row deleted off screen is not seen folding', (t) async {
      // one a day: blocks far down the list are not built until scrolled to
      final many = [
        for (var d = 1; d <= 28; d++)
          sampleTx('m$d', DateTime(now.year, now.month, d), paise: 100),
      ];
      final repo = await _pumpHome(t, txs: many);
      await repo.deleteTx(many.first); // the oldest, at the bottom
      await t.pumpAndSettle();
      final scroll = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      // the far end moves as rows are built
      for (var i = 0; i < 3; i++) {
        scroll.jumpTo(scroll.maxScrollExtent);
        await t.pump();
      }
      expect(row('m2'), findsOneWidget);
      expect(row('m1'), findsNothing);
    });
  });

  group('search covers all dates and more than notes', () {
    final txs = [
      sampleTx('1', thisMonth, note: 'Coffee', paise: 12000, categoryId: 'e0'),
      sampleTx(
        '2',
        longAgo,
        note: 'Zomato dinner',
        paise: 45050,
        categoryId: 'e0',
      ),
      sampleTx(
        '3',
        longAgo,
        note: 'Weekly shop',
        paise: 99900,
        categoryId: 'e1',
        accountId: 'a2',
      ),
    ];

    testWidgets('finds a note from another month / year', (t) async {
      await _pumpHome(t, txs: txs);
      expect(
        find.textContaining('Zomato dinner'),
        findsNothing,
      ); // not in this month's list
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'zomato');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
      expect(find.textContaining('Coffee'), findsNothing);
      expect(find.text('1 result across all dates'), findsOneWidget);
    });

    testWidgets('also matches category, account and amount', (t) async {
      await _pumpHome(t, txs: txs);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      Future<void> search(String q) async {
        await t.enterText(find.byType(TextField), q);
        await t.pump(const Duration(milliseconds: 300)); // typing pause
        await t.pumpAndSettle();
      }

      await search('groceries'); // category
      expect(find.textContaining('Weekly shop'), findsOneWidget);
      await search('hdfc'); // account
      expect(find.textContaining('Weekly shop'), findsOneWidget);
      await search('450.50'); // amount
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
      await search('no such thing');
      expect(find.textContaining('No transactions match'), findsOneWidget);
    });

    testWidgets('an empty search box shows only the box: no recent notes', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget); // the search box
      expect(find.text('Recent notes'), findsNothing);
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byIcon(Icons.history), findsNothing);
      // nothing from the history is offered, and nothing is listed yet
      expect(find.textContaining('Zomato dinner'), findsNothing);
      expect(find.textContaining('result'), findsNothing);
      expect(find.textContaining('Total'), findsNothing);
      // typing still works as before
      await t.enterText(find.byType(TextField), 'zomato');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
      // emptying the box again clears the results and offers nothing in their place
      await t.enterText(find.byType(TextField), '');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      expect(find.textContaining('Zomato dinner'), findsNothing);
      expect(find.text('Recent notes'), findsNothing);
      expect(find.byType(ActionChip), findsNothing);
    });
  });

  group('transaction list design', () {
    final now = DateTime.now();
    // two different days, both inside the current month
    final d2 = DateTime(now.year, now.month, 2, 12);
    final d3 = DateTime(now.year, now.month, 3, 12);
    final txs = [
      sampleTx(
        '1',
        d3.add(const Duration(hours: 1)),
        note: 'Coffee',
        paise: 12000,
        categoryId: 'e0',
      ),
      sampleTx('2', d3, note: 'Lunch', paise: 25000, categoryId: 'e0'),
      Tx(
        id: '3',
        type: TxType.income,
        amount: 500000,
        accountId: 'a1',
        categoryId: 'i1',
        note: 'Salary',
        date: d3.subtract(const Duration(hours: 1)),
      ),
      sampleTx('4', d2, note: '', paise: 9900, categoryId: 'e1'),
      Tx(
        id: '5',
        type: TxType.transfer,
        amount: 100000,
        accountId: 'a1',
        toAccountId: 'a2',
        note: '',
        date: d2.subtract(const Duration(hours: 1)),
      ),
      Tx(
        id: '6',
        type: TxType.transfer,
        amount: 50000,
        accountId: 'a2',
        toAccountId: 'a1',
        note: 'Rent share',
        date: d2.subtract(const Duration(hours: 2)),
      ),
    ];
    ColorScheme scheme(WidgetTester t) =>
        Theme.of(t.element(find.byType(HomeScreen))).colorScheme;
    Finder row(String id) => find.byKey(Key('tx-row-$id'));
    Finder dayCard(DateTime d) =>
        find.byKey(Key('day-card-${d.year}-${d.month}-${d.day}'));
    Text titleOf(WidgetTester t, String id) =>
        t.widget<ListTile>(row(id)).title as Text;
    Text subtitleOf(WidgetTester t, String id) =>
        t.widget<ListTile>(row(id)).subtitle as Text;

    testWidgets('entries of the same date are one block, split by hairlines', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      final card = dayCard(d3);
      expect(card, findsOneWidget);
      for (final id in ['1', '2', '3']) {
        expect(
          find.descendant(of: card, matching: row(id)),
          findsOneWidget,
          reason: 'row $id in the day block',
        );
      }
      expect(
        find.descendant(of: card, matching: find.byType(Divider)),
        findsNWidgets(2),
      );
      // only a hairline between rows (newest first: 1, 2, 3)
      final r1 = t.getRect(row('1')),
          r2 = t.getRect(row('2')),
          r3 = t.getRect(row('3'));
      expect(r2.top - r1.bottom, closeTo(1, 0.5));
      expect(r3.top - r2.bottom, closeTo(1, 0.5));
      // one soft rounded block, no outline
      final w = t.widget<Card>(card);
      expect(w.color, isNull); // the theme's card colour
      expect(w.shape, isNull);
    });

    testWidgets(
      'different dates are clearly separate: header and a gap between blocks',
      (t) async {
        await _pumpHome(t, txs: txs);
        expect(dayCard(d3), findsOneWidget);
        expect(dayCard(d2), findsOneWidget);
        final upper = t.getRect(dayCard(d3)), lower = t.getRect(dayCard(d2));
        expect(
          lower.top - upper.bottom,
          greaterThan(20),
        ); // date header sits between
        final header = find.byKey(
          Key('day-header-${d2.year}-${d2.month}-${d2.day}'),
        );
        // the 2nd can be today or yesterday, which the header says in words
        final near = dayLabel(d2);
        expect(
          find.descendant(
            of: header,
            matching: find.textContaining(
              near == 'Today' || near == 'Yesterday' ? near : '2 ',
            ),
          ),
          findsWidgets,
        );
      },
    );

    testWidgets('no coloured edge bar on the left of the rows', (t) async {
      await _pumpHome(t, txs: txs);
      for (final box in t.widgetList<DecoratedBox>(
        find.descendant(of: dayCard(d3), matching: find.byType(DecoratedBox)),
      )) {
        final d = box.decoration;
        if (d is BoxDecoration && d.border is Border) {
          expect(
            (d.border as Border).left.width,
            0,
            reason: 'a left bar is still drawn',
          );
        }
      }
    });

    testWidgets(
      'the note is the main text; category and account go underneath',
      (t) async {
        await _pumpHome(t, txs: txs);
        expect(titleOf(t, '1').data, 'Coffee');
        expect(subtitleOf(t, '1').data, 'Food & Dining • Cash');
        expect(titleOf(t, '3').data, 'Salary');
        expect(
          subtitleOf(t, '3').data,
          'Salary • Cash',
        ); // income category is "Salary" too
      },
    );

    testWidgets('without a note the category is the main text', (t) async {
      await _pumpHome(t, txs: txs);
      expect(titleOf(t, '4').data, 'Groceries');
      expect(subtitleOf(t, '4').data, 'Cash');
    });

    testWidgets(
      'transfers: note or "Transfer" as the main text, the route underneath',
      (t) async {
        await _pumpHome(t, txs: txs);
        expect(titleOf(t, '5').data, 'Transfer');
        expect(subtitleOf(t, '5').data, 'Cash → HDFC Savings');
        expect(titleOf(t, '6').data, 'Rent share');
        expect(subtitleOf(t, '6').data, 'HDFC Savings → Cash');
      },
    );

    testWidgets('only income is coloured, and marked with a plus', (t) async {
      await _pumpHome(t, txs: txs);
      final expense = t.widget<Text>(
        find.descendant(of: row('1'), matching: find.text('₹120')),
      );
      final income = t.widget<Text>(
        find.descendant(of: row('3'), matching: find.text('+₹5,000')),
      );
      expect(expense.style!.color, scheme(t).onSurface);
      expect(income.style!.color, AppColors.fallback.income);
    });

    testWidgets('the month card leads with what is left', (t) async {
      await _pumpHome(t, txs: txs);
      final hero = find.byKey(const Key('month-hero'));
      Finder inHero(String s) =>
          find.descendant(of: hero, matching: find.text(s));
      expect(inHero('Left this month'), findsOneWidget);
      // 5,000 income less 120 + 250 + 99 spent
      expect(inHero('₹4,531.00'), findsOneWidget);
      expect(inHero('₹469'), findsOneWidget);
      expect(inHero('₹5,000'), findsOneWidget);
    });

    testWidgets('without income the month card leads with spending', (t) async {
      await _pumpHome(t, txs: [txs.first]);
      expect(find.text('Spent this month'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('overspending is said, not shown as a minus', (t) async {
      await _pumpHome(
        t,
        txs: [
          txs.first,
          Tx(
            id: 'i',
            type: TxType.income,
            amount: 2000,
            accountId: 'a1',
            date: d3,
          ),
        ],
      );
      expect(find.text('Over income this month'), findsOneWidget);
      expect(find.text('₹100.00'), findsOneWidget);
    });

    testWidgets(
      'searching by note still finds the entry; results use the same rows',
      (t) async {
        await _pumpHome(t, txs: txs);
        await t.tap(find.byTooltip('Search'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), 'coffee');
        await t.pump(const Duration(milliseconds: 300)); // typing pause
        await t.pumpAndSettle();
        expect(row('1'), findsOneWidget);
        expect(row('2'), findsNothing);
        expect(find.byType(Divider), findsNothing);
      },
    );
  });

  group('lists refresh only when the data changes', () {
    testWidgets('a saved entry shows up in the Transactions list', (t) async {
      final repo = await _pumpHome(t);
      expect(find.textContaining('Brand new'), findsNothing);
      await repo.saveTx(
        sampleTx('n', now, note: 'Brand new', categoryId: 'e0'),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Brand new'), findsOneWidget);
    });

    testWidgets('typing is searched once, after the pause', (t) async {
      final repo = await _pumpHome(
        t,
        txs: [sampleTx('1', now, note: 'Zomato dinner')],
      );
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'zo');
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.byType(TextField), 'zomato');
      expect(repo.searchCalls, 0); // still typing
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(repo.searchCalls, 1);
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
    });
  });

  group('Reports category list', () {
    final now = DateTime.now();
    final txs = [
      sampleTx('1', now, note: 'Coffee', paise: 12000, categoryId: 'e0'),
      sampleTx('2', now, note: 'Veg', paise: 8000, categoryId: 'e1'),
      sampleTx('3', now, note: 'Shop', paise: 123456, categoryId: 'e2'),
    ];

    Future<void> openReports(WidgetTester t, {Size? size}) async {
      await _pumpHome(t, txs: txs);
      if (size != null) {
        t.view.physicalSize = size;
        await t.pumpAndSettle();
      }
      await t.tap(
        find.descendant(
          of: find.byType(PillNavBar),
          matching: find.text('Reports'),
        ),
      );
      await t.pumpAndSettle();
    }

    Finder row(String id) => find.byKey(Key('cat-row-$id'));
    Finder inRow(String id, String text) =>
        find.descendant(of: row(id), matching: find.text(text));
    Text txt(WidgetTester t, Finder f) => t.widget<Text>(f);

    testWidgets('has the total on top and one row per category', (t) async {
      await openReports(t);
      expect(inRow('e2', 'Shopping'), findsOneWidget);
      expect(inRow('e2', '₹1,234.56'), findsOneWidget);
      expect(inRow('e2', '86%'), findsOneWidget);
      expect(inRow('e0', '₹120.00'), findsOneWidget);
      expect(inRow('e0', '8%'), findsOneWidget);
      expect(inRow('e1', '₹80.00'), findsOneWidget);
      expect(inRow('e1', '6%'), findsOneWidget);
      final total = find.byKey(const Key('cat-total'));
      expect(
        find.descendant(of: total, matching: find.text('Total spent')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: total, matching: find.text('₹1,434.56')),
        findsOneWidget,
      );
      expect(
        t.widget<Text>(find.byKey(const Key('report-summary'))).data,
        'Income ₹0 · Saved -₹1,434.56',
      );
    });

    testWidgets('tapping a category unfolds its entries, again folds them', (
      t,
    ) async {
      await openReports(t);
      expect(find.byKey(const Key('cat-entries')), findsNothing);
      await t.tap(row('e0'));
      await t.pumpAndSettle();
      // the same row as on Transactions, opening the editor
      await t.tap(find.widgetWithText(TxTile, 'Coffee'));
      await t.pumpAndSettle();
      expect(find.byType(TxEditScreen), findsOneWidget);
      await _back(t);
      expect(
        find.descendant(
          of: find.byKey(const Key('cat-entries')),
          matching: find.text('Coffee'),
        ),
        findsOneWidget,
      );
      expect(find.text('Shop'), findsNothing); // only that category's entries
      await t.tap(inRow('e0', '8%')); // the header, not the unfolded panel
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cat-entries')), findsNothing);
    });

    testWidgets('biggest first, total above', (t) async {
      await openReports(t);
      double y(String id) => t.getTopLeft(row(id)).dy;
      expect(y('e2'), lessThan(y('e0')));
      expect(y('e0'), lessThan(y('e1')));
      expect(
        t.getTopLeft(find.byKey(const Key('cat-total'))).dy,
        lessThan(y('e2')),
      );
    });

    testWidgets('names, amounts and shares line up from row to row', (t) async {
      await openReports(t);
      Set<double> edge(Map<String, String> of, double Function(Rect) side) => {
        for (final e in of.entries) side(t.getRect(inRow(e.key, e.value))),
      };
      final names = {
        'e2': 'Shopping',
        'e0': 'Food & Dining',
        'e1': 'Groceries',
      };
      final amounts = {'e2': '₹1,234.56', 'e0': '₹120.00', 'e1': '₹80.00'};
      final shares = {'e2': '86%', 'e0': '8%', 'e1': '6%'};
      expect(edge(names, (r) => r.left), hasLength(1));
      expect(edge(amounts, (r) => r.right), hasLength(1));
      expect(edge(shares, (r) => r.right), hasLength(1));
      final amount = txt(t, inRow('e0', '₹120.00'));
      expect(
        amount.style!.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      expect(amount.style!.fontSize, greaterThanOrEqualTo(16));
    });

    testWidgets('the period pill switches to the whole year', (t) async {
      await openReports(t);
      await t.tap(find.byKey(const Key('period-pill')));
      await t.pumpAndSettle();
      await t.tap(find.text('Year'));
      await t.pumpAndSettle();
      expect(find.text('${DateTime.now().year}'), findsOneWidget);
      expect(row('e2'), findsOneWidget);
    });

    testWidgets(
      'a long category name is cut with an ellipsis, not pushed into the numbers',
      (t) async {
        await openReports(t, size: const Size(340, 800));
        expect(t.takeException(), isNull);
        final name = t.getRect(inRow('e0', 'Food & Dining'));
        final amount = t.getRect(inRow('e0', '₹120.00'));
        expect(name.right, lessThanOrEqualTo(amount.left + 0.5));
      },
    );
  });

  group('the Budgets tab', () {
    for (final scale in [1.0, 1.6]) {
      testWidgets('five labels fit a narrow phone, text x$scale', (t) async {
        await loadAppFonts();
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpHome(t);
        t.view.physicalSize = const Size(360, 640);
        await t.pumpAndSettle();
        for (final l in [
          'Transactions',
          'Reports',
          'Budgets',
          'Accounts',
          'More',
        ]) {
          final label = find.descendant(
            of: find.byType(PillNavBar),
            matching: find.text(l),
          );
          expect(
            t.renderObject<RenderParagraph>(label).didExceedMaxLines,
            isFalse,
          );
          expect(t.getRect(label).width, lessThanOrEqualTo(72.5), reason: l);
        }
      });
    }

    testWidgets('second tab, with no Add transaction button', (t) async {
      await _pumpHome(t);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      expect(_tab(t), 1);
      expect(find.byType(FloatingActionButton), findsNothing);
      await t.tap(find.text('Reports'));
      await t.pumpAndSettle();
      expect(_tab(t), 2);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('empty page offers a monthly cap, shown on the top card', (
      t,
    ) async {
      final repo = await _pumpHome(t, txs: [sampleTx('1', now, paise: 120000)]);
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('empty-overall')));
      await t.pumpAndSettle();
      _slide(t, 100000);
      await t.pump();
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      expect(repo.budgets.single.isOverall, isTrue);
      expect(find.text('Overall budget'), findsOneWidget);
      expect(find.text('Over by ₹200'), findsOneWidget);
      expect(find.text('Per day'), findsNothing);
    });

    testWidgets('the most used budget is listed first', (t) async {
      final repo = await _pumpHome(
        t,
        txs: [sampleTx('1', now, categoryId: 'e1', paise: 90000)],
      );
      for (final id in ['e0', 'e1']) {
        await repo.saveBudget(Budget(id: id, categoryId: id, amount: 100000));
      }
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.byKey(const Key('budget-e1'))).dy,
        lessThan(t.getTopLeft(find.byKey(const Key('budget-e0'))).dy),
      );
    });

    testWidgets('a note budget can be added, shown and deleted', (t) async {
      final repo = await _pumpHome(
        t,
        txs: [sampleTx('1', now, note: 'Swiggy lunch', paise: 90000)],
      );
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('add-budget')));
      await t.pumpAndSettle();
      await t.tap(find.text('Note'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('budget-note')), 'swiggy');
      _slide(t, 100000);
      await t.pump();
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      expect(repo.budgets.single.note, 'swiggy');
      // already past 80%: marked, so no notification straight away
      expect(repo.budgets.single.alerted, endsWith(':80'));
      expect(find.text('₹100 left'), findsOneWidget);
      expect(find.text('₹900 of ₹1,000 · Almost used'), findsOneWidget);
      await _menu(t, repo.budgets.single.id, 'Delete');
      await t.pumpAndSettle();
      await t.tap(find.text('Delete').last);
      await t.pumpAndSettle();
      expect(repo.budgets, isEmpty);
    });

    testWidgets('a row unfolds only its own expenses, all of them', (t) async {
      final repo = await _pumpHome(
        t,
        txs: [
          for (var i = 0; i < 20; i++)
            sampleTx('$i', now, categoryId: 'e0', note: 'meal $i', paise: 100),
          sampleTx('x', now, categoryId: 'e1', note: 'milk', paise: 100),
        ],
      );
      await repo.saveBudget(Budget(id: 'b', categoryId: 'e0', amount: 100000));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cat-entries')), findsNothing);
      await t.tap(find.byKey(const Key('expand-b')));
      await t.pumpAndSettle();
      expect(find.text('milk'), findsNothing);
      expect(find.textContaining('meal '), findsNWidgets(20));
      await t.ensureVisible(find.text('meal 19'));
      await t.pumpAndSettle();
      expect(find.text('meal 19').hitTestable(), findsOneWidget);
      await t.tap(find.byKey(const Key('expand-b')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cat-entries')), findsNothing);
    });

    testWidgets('an unfolded expense shows its extras and can be edited', (
      t,
    ) async {
      final repo = await _pumpHome(
        t,
        txs: [
          Tx(
            id: '1',
            type: TxType.expense,
            amount: 5000,
            accountId: 'a1',
            categoryId: 'e0',
            note: 'lunch',
            comment: 'with team',
            receipt: 'r.enc',
            date: now,
          ),
        ],
      );
      await repo.saveBudget(Budget(id: 'b', categoryId: 'e0', amount: 100000));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('expand-b')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('comment-icon-1')), findsOneWidget);
      expect(find.byIcon(Icons.receipt), findsOneWidget);
      await t.tap(find.text('lunch'));
      await t.pumpAndSettle();
      expect(
        t.widget<TxEditScreen>(find.byType(TxEditScreen)).existing!.id,
        '1',
      );
    });

    testWidgets('editing keeps an odd amount until the slider is moved', (
      t,
    ) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'b', categoryId: 'e0', amount: 123450));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await _menu(t, 'b', 'Edit');
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      expect(repo.budgets.single.amount, 123450);
      await _menu(t, 'b', 'Edit');
      await t.tap(find.byKey(const Key('limit-plus')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      expect(repo.budgets.single.amount, 130000);
    });

    testWidgets('a huge saved limit opens, and large text still fits', (
      t,
    ) async {
      await loadAppFonts();
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final repo = await _pumpHome(t);
      t.view.physicalSize = const Size(360, 780);
      await repo.saveBudget(
        Budget(id: 'b', categoryId: 'e0', amount: 5000000000),
      );
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _menu(t, 'b', 'Edit');
      expect(t.takeException(), isNull);
      final slider = t.widget<Slider>(find.byKey(const Key('budget-amount')));
      expect(slider.value, 5000000000);
      expect(slider.max, greaterThan(slider.value));
    });

    testWidgets('dragging to the far end makes room to go higher', (t) async {
      await _pumpHome(t);
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('empty-overall')));
      await t.pumpAndSettle();
      final slider = find.byKey(const Key('budget-amount'));
      await t.drag(slider, const Offset(600, 0));
      await t.pumpAndSettle();
      expect(t.widget<Slider>(slider).value, 1000000);
      expect(t.widget<Slider>(slider).max, 2000000);
      // the thumb is now half way along the longer range
      await t.drag(slider, const Offset(600, 0));
      await t.pumpAndSettle();
      expect(t.widget<Slider>(slider).value, 2000000);
    });

    testWidgets('a swipe or tap on the track leaves the limit alone', (
      t,
    ) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'b', categoryId: 'e0', amount: 123450));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await _menu(t, 'b', 'Edit');
      final slider = find.byKey(const Key('budget-amount'));
      double value() => t.widget<Slider>(slider).value;
      final track = t.getRect(slider);
      // on the empty track, then on the thumb: rest, then swipe up
      for (final from in [
        track.center,
        Offset(track.left + 24 + (track.width - 48) * 0.12345, track.center.dy),
      ]) {
        final g = await t.startGesture(from);
        await t.pump(const Duration(milliseconds: 200));
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(0, -20));
          await t.pump();
        }
        await g.up();
        await t.pumpAndSettle();
        expect(value(), 123450);
        await t.tapAt(from);
        await t.pumpAndSettle();
        expect(value(), 123450);
      }
    });

    testWidgets('Cancel on the delete question keeps the budget', (t) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'b', categoryId: 'e0', amount: 100000));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await _menu(t, 'b', 'Delete');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(repo.budgets, hasLength(1));
    });

    testWidgets('the overall card has its own menu, not the card tap', (
      t,
    ) async {
      final repo = await _pumpHome(t);
      await repo.saveBudget(Budget(id: 'o', amount: 100000));
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menu-o')));
      await t.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Edit budget'), findsNothing);
    });

    testWidgets('the recent average does not undo a moved slider', (t) async {
      final repo = await _pumpHome(
        t,
        txs: [
          sampleTx(
            '1',
            DateTime(now.year, now.month - 1, 10),
            categoryId: 'e0',
            paise: 90000,
          ),
        ],
      );
      await t.tap(find.text('Budgets'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('empty-category')));
      await t.pumpAndSettle();
      _slide(t, 200000);
      await t.tap(find.byKey(const Key('budget-category')));
      await t.pumpAndSettle();
      await t.tap(find.text('Food & Dining').last);
      await t.pumpAndSettle();
      expect(find.text('Recent average ₹900'), findsOneWidget);
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      expect(repo.budgets.single.amount, 200000);
    });
  });

  group('the Accounts tab', () {
    Finder navItem(String label) => find.descendant(
      of: find.byType(PillNavBar),
      matching: find.text(label),
    );

    testWidgets('the bottom bar says Accounts', (t) async {
      await _pumpHome(t);
      expect(navItem('Accounts'), findsOneWidget);
      expect(navItem('Manage'), findsNothing);
      expect(navItem('Transactions'), findsOneWidget);
      expect(navItem('Reports'), findsOneWidget);
      expect(navItem('Budgets'), findsOneWidget);
      expect(navItem('More'), findsOneWidget);
    });

    testWidgets('it opens the accounts and categories page', (t) async {
      await _pumpHome(t);
      await t.tap(navItem('Accounts'));
      await t.pumpAndSettle();
      expect(find.text('Total balance'), findsOneWidget);
      expect(find.byKey(const Key('add-account')), findsOneWidget);
      expect(find.byKey(const Key('edit-categories-expense')), findsOneWidget);
      // no floating Add button competing with the page's own
      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });

  group('Transactions tab and list icons', () {
    final txs = [
      sampleTx('1', thisMonth, note: 'Coffee', paise: 12000, categoryId: 'e0'),
    ];
    Finder navItem(String label) => find.descendant(
      of: find.byType(PillNavBar),
      matching: find.text(label),
    );

    testWidgets(
      'tapping Transactions while searching shows the transaction list',
      (t) async {
        await _pumpHome(t, txs: txs);
        await t.tap(find.byTooltip('Search'));
        await t.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget); // search is open
        await t.tap(navItem('Transactions'));
        await t.pumpAndSettle();
        expect(find.byType(TextField), findsNothing); // search closed
        expect(find.byTooltip('Search'), findsOneWidget); // normal header
        expect(
          find.textContaining('Coffee'),
          findsOneWidget,
        ); // the month's list
      },
    );

    testWidgets(
      'coming back to Transactions from another tab also leaves search',
      (t) async {
        await _pumpHome(t, txs: txs);
        await t.tap(find.byTooltip('Search'));
        await t.pumpAndSettle();
        await t.tap(navItem('Reports'));
        await t.pumpAndSettle();
        await t.tap(navItem('Transactions'));
        await t.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(find.textContaining('Coffee'), findsOneWidget);
      },
    );

    testWidgets('search text and filters are cleared when the tab is tapped', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'coffee');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      await t.tap(navItem('Transactions'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });

    testWidgets('list rows lead with a tinted category icon', (t) async {
      await _pumpHome(t, txs: txs);
      final row = find.byType(TxTile);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(IconBox)),
        findsOneWidget,
      );
    });
  });

  group('search filters', () {
    final txs = [
      sampleTx('1', thisMonth, note: 'Coffee', paise: 12000, categoryId: 'e0'),
      sampleTx(
        '2',
        longAgo,
        note: 'Zomato dinner',
        paise: 45050,
        categoryId: 'e0',
      ),
      sampleTx(
        '3',
        longAgo,
        note: 'Weekly shop',
        paise: 99900,
        categoryId: 'e1',
        accountId: 'a2',
      ),
    ];

    Future<void> openSearch(WidgetTester t) async {
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
    }

    Future<void> openSheet(WidgetTester t) async {
      await t.tap(find.byTooltip('Filters'));
      await t.pumpAndSettle();
      expect(find.text('Filters'), findsOneWidget);
    }

    Future<void> apply(WidgetTester t) async {
      await t.tap(find.byKey(const Key('filter-apply')));
      await t.pumpAndSettle();
    }

    Future<void> pick(WidgetTester t, String dropdownKey, String item) async {
      await t.tap(find.byKey(Key(dropdownKey)));
      await t.pumpAndSettle();
      await t.tap(find.text(item).last);
      await t.pumpAndSettle();
    }

    testWidgets('filters alone (no search text) list matching transactions', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await pick(t, 'filter-account', 'HDFC Savings');
      await apply(t);
      expect(find.textContaining('Weekly shop'), findsOneWidget);
      expect(find.textContaining('Zomato dinner'), findsNothing);
      expect(find.byKey(const Key('chip-account')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-account')),
          matching: find.text('HDFC Savings'),
        ),
        findsOneWidget,
      );
      expect(find.text('1 result across all dates'), findsOneWidget);
    });

    testWidgets('category filter', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-category')));
      await t.pumpAndSettle();
      await t.tap(find.text('Food & Dining'));
      await t.tap(find.byKey(const Key('filter-category-done')));
      await t.pumpAndSettle();
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget);
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
      expect(find.textContaining('Weekly shop'), findsNothing);
      expect(find.text('2 results across all dates'), findsOneWidget);
    });

    testWidgets('category filter takes several ticked categories', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-category')));
      await t.pumpAndSettle();
      await t.tap(find.text('Food & Dining'));
      await t.tap(find.text('Groceries'));
      await t.tap(find.byKey(const Key('filter-category-done')));
      await t.pumpAndSettle();
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget);
      expect(find.textContaining('Weekly shop'), findsOneWidget);
      expect(find.text('3 results across all dates'), findsOneWidget);
    });

    testWidgets('select-all icon ticks every category, again clears', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-category')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('filter-category-all')));
      await t.pumpAndSettle();
      expect(
        t
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((c) => c.value == true),
        isTrue,
      );
      await t.tap(find.byKey(const Key('filter-category-all')));
      await t.pumpAndSettle();
      expect(
        t
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .any((c) => c.value == true),
        isFalse,
      );
    });

    testWidgets('search keeps keyboard focus after the box has expanded', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      final field = t.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('amount range (min and max)', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.enterText(find.byKey(const Key('filter-min')), '100');
      await t.enterText(find.byKey(const Key('filter-max')), '500');
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget); // 120
      expect(find.textContaining('Zomato dinner'), findsOneWidget); // 450.50
      expect(find.textContaining('Weekly shop'), findsNothing); // 999
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-amount')),
          matching: find.text('₹100 – ₹500'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('min only and max only', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.enterText(find.byKey(const Key('filter-min')), '500');
      await apply(t);
      expect(find.textContaining('Weekly shop'), findsOneWidget);
      expect(find.textContaining('Coffee'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-amount')),
          matching: find.text('≥ ₹500'),
        ),
        findsOneWidget,
      );
      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-reset')));
      await t.pump();
      await t.enterText(find.byKey(const Key('filter-max')), '200');
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget);
      expect(find.textContaining('Weekly shop'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-amount')),
          matching: find.text('≤ ₹200'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a reversed range is swapped', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.enterText(find.byKey(const Key('filter-min')), '500');
      await t.enterText(find.byKey(const Key('filter-max')), '100');
      await apply(t);
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-amount')),
          matching: find.text('₹100 – ₹500'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Coffee'), findsOneWidget);
    });

    testWidgets('time period: this month / last month / this year', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-period-month')));
      await t.pump();
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget);
      expect(find.textContaining('Zomato dinner'), findsNothing);
      expect(
        find.text('1 result'),
        findsOneWidget,
      ); // no "across all dates" when a period is set
      expect(
        find.descendant(
          of: find.byKey(const Key('chip-period')),
          matching: find.text('This month'),
        ),
        findsOneWidget,
      );

      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-period-last')));
      await t.pump();
      await apply(t);
      expect(find.textContaining('Coffee'), findsNothing);
      expect(find.text('No transactions match these filters.'), findsOneWidget);

      await openSheet(t);
      await t.tap(find.byKey(const Key('filter-period-year')));
      await t.pump();
      await apply(t);
      expect(find.textContaining('Coffee'), findsOneWidget);
      expect(find.textContaining('Zomato dinner'), findsNothing); // last year
    });

    testWidgets('filters combine with the search text', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await t.enterText(find.byType(TextField), 'zomato');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      expect(find.textContaining('Zomato dinner'), findsOneWidget);
      await openSheet(t);
      await pick(t, 'filter-account', 'HDFC Savings');
      await apply(t);
      expect(
        find.textContaining('Zomato dinner'),
        findsNothing,
      ); // paid from Cash, not HDFC
      expect(
        find.textContaining('No transactions match "zomato"'),
        findsOneWidget,
      );
    });

    testWidgets('Reset also clears the account just picked', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await pick(t, 'filter-account', 'HDFC Savings');
      await t.tap(find.byKey(const Key('filter-reset')));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('filter-account')),
          matching: find.text('Any account'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('chips can be removed one by one or all at once', (t) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await pick(t, 'filter-account', 'Cash');
      await t.enterText(find.byKey(const Key('filter-min')), '100');
      await apply(t);
      expect(find.byKey(const Key('chip-account')), findsOneWidget);
      expect(find.byKey(const Key('chip-amount')), findsOneWidget);
      // remove the account chip only
      await t.tap(
        find.descendant(
          of: find.byKey(const Key('chip-account')),
          matching: find.byType(Icon),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chip-account')), findsNothing);
      expect(find.byKey(const Key('chip-amount')), findsOneWidget);
      // clear everything: an empty search page (no results, no recent notes)
      await t.tap(find.byKey(const Key('chip-clear-all')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chip-amount')), findsNothing);
      expect(find.text('Recent notes'), findsNothing);
      expect(find.textContaining('result'), findsNothing);
    });

    testWidgets('the Filters button shows a badge while filters are active', (
      t,
    ) async {
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      Badge badge() => t.widget<Badge>(
        find.descendant(
          of: find.byTooltip('Filters'),
          matching: find.byType(Badge),
        ),
      );
      expect(badge().isLabelVisible, isFalse);
      await openSheet(t);
      await t.enterText(find.byKey(const Key('filter-min')), '1');
      await apply(t);
      expect(badge().isLabelVisible, isTrue);
    });

    testWidgets('Reset clears the sheet; closing search drops the filters', (
      t,
    ) async {
      final exit = await _mockSystemExit(t);
      await _pumpHome(t, txs: txs);
      await openSearch(t);
      await openSheet(t);
      await t.enterText(find.byKey(const Key('filter-min')), '100');
      await t.tap(find.byKey(const Key('filter-reset')));
      await t.pump();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('filter-min')))
            .controller!
            .text,
        isEmpty,
      );
      await t.enterText(find.byKey(const Key('filter-min')), '100');
      await apply(t);
      expect(find.byKey(const Key('chip-amount')), findsOneWidget);
      await _back(t); // back gesture closes the search...
      expect(find.byType(TextField), findsNothing);
      expect(exit.calls, 0);
      await openSearch(t); // ...and reopening starts clean
      expect(find.byKey(const Key('chip-amount')), findsNothing);
      expect(find.text('Recent notes'), findsNothing);
      expect(find.textContaining('result'), findsNothing);
    });
  });

  group('back gesture', () {
    testWidgets('closes the search box instead of leaving the app', (t) async {
      final exit = await _mockSystemExit(t);
      await _pumpHome(t);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await _back(t);
      expect(find.byType(TextField), findsNothing); // search closed
      expect(
        find.byTooltip('Search'),
        findsOneWidget,
      ); // normal Transactions header
      expect(find.text('Press back again to exit'), findsNothing);
      expect(exit.calls, 0);
      expect(_tab(t), 0);
    });

    testWidgets('closing search clears the typed text', (t) async {
      await _mockSystemExit(t);
      await _pumpHome(t, txs: [sampleTx('1', DateTime.now(), note: 'Coffee')]);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'coffee');
      await t.pump(const Duration(milliseconds: 300)); // typing pause
      await t.pumpAndSettle();
      await _back(t);
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });

    testWidgets('from another tab goes back to Transactions', (t) async {
      final exit = await _mockSystemExit(t);
      await _pumpHome(t);
      await t.tap(find.text('Reports'));
      await t.pumpAndSettle();
      expect(_tab(t), 2);
      await _back(t);
      expect(_tab(t), 0);
      expect(exit.calls, 0);
      await t.tap(
        find.descendant(
          of: find.byType(PillNavBar),
          matching: find.text('Accounts'),
        ),
      );
      await t.pumpAndSettle();
      expect(_tab(t), 3);
      await _back(t);
      expect(_tab(t), 0);
      expect(exit.calls, 0);
    });

    testWidgets('on Transactions it takes two back presses to exit', (t) async {
      final exit = await _mockSystemExit(t);
      await _pumpHome(t);
      await _back(t);
      expect(find.text('Press back again to exit'), findsOneWidget);
      expect(exit.calls, 0);
      await _back(t);
      expect(exit.calls, 1);
    });

    testWidgets('a handled back resets the double-press timer', (t) async {
      final exit = await _mockSystemExit(t);
      await _pumpHome(t);
      await _back(t); // 1st press: toast
      await t.tap(find.byTooltip('Search'));
      await t.pumpAndSettle();
      await _back(t); // closes search
      await _back(t); // starts the double-press again, must NOT exit
      expect(exit.calls, 0);
      expect(find.text('Press back again to exit'), findsOneWidget);
    });
  });

  group('BackGuard', () {
    testWidgets('a second press after the window expires does not exit', (
      t,
    ) async {
      var exited = 0;
      await t.pumpWidget(
        MaterialApp(
          home: BackGuard(
            window: const Duration(milliseconds: 100),
            onBack: () => false,
            onExit: () => exited++,
            child: const Scaffold(body: Text('page')),
          ),
        ),
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(exited, 0);
      expect(find.text('Press back again to exit'), findsOneWidget);
    });
  });
}
