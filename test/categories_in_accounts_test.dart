import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/core/repo.dart';
import 'package:silentwallet/screens/accounts_screen.dart';
import 'package:silentwallet/screens/backup_screen.dart';
import 'package:silentwallet/screens/more_screen.dart';
import 'package:silentwallet/screens/recurring_screen.dart';
import 'package:silentwallet/screens/widgets.dart';
import 'package:silentwallet/services/lock.dart';
import 'package:silentwallet/services/settings.dart';
import 'package:silentwallet/theme.dart';

import 'test_support.dart';

FakeRepo _repo({int extra = 0, List<Tx> txs = const []}) {
  final r = FakeRepo(txs: txs);
  r.accounts = sampleAccounts();
  r.categories = sampleCategories(extraCustom: extra);
  return r;
}

Future<void> _pump(
  WidgetTester t,
  Widget page,
  FakeRepo repo, {
  Size size = const Size(393, 851),
}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = await Settings.load();
  t.view.devicePixelRatio = 1.0;
  t.view.physicalSize = size;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<Repo>.value(value: repo),
        ChangeNotifierProvider<Settings>.value(value: settings),
        ChangeNotifierProvider<LockController>.value(
          value: LockController(settings),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: compactText,
        home: Scaffold(body: page),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Finder _chip(String id) => find.byKey(Key('cat-chip-$id'));
Finder _account(String id) => find.byKey(Key('account-$id'));
final _editCategories = find.byKey(const Key('edit-categories-expense'));
final _editIncome = find.byKey(const Key('edit-categories-income'));
final _addAccount = find.byKey(const Key('add-account'));
Finder _scrollable() => find.byType(Scrollable).first;
Future<void> _show(WidgetTester t, Finder f) =>
    t.scrollUntilVisible(f, 200, scrollable: _scrollable());

/// The pencil shown on an item while its section is in edit mode.
Finder _pencil(Finder item) =>
    find.descendant(of: item, matching: find.byIcon(Icons.edit_outlined));

void main() {
  testWidgets('"Make active" skips the dates missed while paused', (t) async {
    final repo = _repo()
      ..recurring = [
        Recurring(
          id: 'r',
          title: 'Rent',
          type: TxType.expense,
          amount: 100,
          accountId: sampleAccounts().first.id,
          frequency: Frequency.monthly,
          nextDue: DateTime(2020, 1, 15),
          anchorDay: 15,
          active: false,
        ),
      ];
    await _pump(t, const RecurringScreen(), repo);
    for (final f in [
      find.byKey(const Key('rules-menu')),
      find.text('Bulk update'),
      find.byKey(const Key('rule-r')),
      find.byKey(const Key('bulk-menu')),
      find.text('Make active'),
    ]) {
      await t.tap(f);
      await t.pumpAndSettle();
    }
    final rule = repo.recurring.single;
    expect(rule.active, isTrue);
    final now = DateTime.now();
    expect(
      rule.nextDue.isBefore(DateTime(now.year, now.month, now.day)),
      isFalse,
    );
    expect(rule.anchorDay, 15);
  });

  testWidgets('bulk update changes the ticked rules only', (t) async {
    Recurring rule(String id, Frequency f, {bool active = true}) => Recurring(
      id: id,
      title: id,
      type: TxType.expense,
      amount: 100,
      accountId: sampleAccounts().first.id,
      frequency: f,
      nextDue: DateTime(2035, 1, 15),
      anchorDay: 15,
      active: active,
    );
    final repo = _repo()
      ..recurring = [
        rule('m', Frequency.monthly, active: false),
        rule('w', Frequency.weekly),
      ];
    Recurring of(String id) => repo.recurring.firstWhere((r) => r.id == id);
    await _pump(t, const RecurringScreen(), repo);
    Future<void> bulk(String action, {bool all = true}) async {
      await t.tap(find.byKey(const Key('rules-menu')));
      await t.pumpAndSettle();
      await t.tap(find.text('Bulk update'));
      await t.pumpAndSettle();
      await t.tap(
        find.byKey(all ? const Key('select-all') : const Key('rule-w')),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('bulk-menu')));
      await t.pumpAndSettle();
      await t.tap(find.text(action));
      await t.pumpAndSettle();
    }

    await bulk('Add on the 1st');
    expect(of('m').onFirst, isTrue);
    expect(of('w').onFirst, isFalse); // weekly cannot
    await bulk('Make active');
    expect(of('m').active, isTrue);
    await bulk('Pause', all: false);
    expect(of('m').active, isTrue);
    expect(of('w').active, isFalse);
    await bulk('Delete rule');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(repo.recurring, hasLength(2));
    await t.tap(find.byKey(const Key('bulk-menu')));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete rule'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await t.pumpAndSettle();
    expect(repo.recurring, isEmpty);
  });

  testWidgets('editing a rule keeps "add on the 1st" until it cannot apply', (
    t,
  ) async {
    final repo = _repo()
      ..recurring = [
        Recurring(
          id: 'r',
          title: 'Rent',
          type: TxType.expense,
          amount: 100,
          accountId: sampleAccounts().first.id,
          frequency: Frequency.monthly,
          nextDue: DateTime(2035, 1, 15),
          anchorDay: 15,
          onFirst: true,
        ),
      ];
    await _pump(t, const RecurringScreen(), repo);
    Future<void> save() async {
      await t.ensureVisible(find.text('Save'));
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
    }

    await t.tap(find.byKey(const Key('rule-r')));
    await t.pumpAndSettle();
    await save();
    expect(repo.recurring.single.onFirst, isTrue);

    await t.tap(find.byKey(const Key('rule-r')));
    await t.pumpAndSettle();
    await t.tap(find.text('Income'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('on-first')), findsNothing);
    await save();
    expect(repo.recurring.single.onFirst, isFalse);
  });

  group('Accounts page: layout and the visible actions', () {
    testWidgets('has a title, a balance card and its three sections', (
      t,
    ) async {
      await _pump(t, const AccountsScreen(), _repo());
      expect(find.text('Accounts'), findsOneWidget);
      expect(find.text('Total balance'), findsOneWidget);
      expect(find.text('Your accounts'), findsOneWidget);
      expect(find.text('Expense categories'), findsOneWidget);
      expect(find.text('HDFC Savings'), findsOneWidget);
      await _show(t, find.text('Income categories'));
      expect(find.text('Income categories'), findsOneWidget);
    });

    testWidgets('the balance card shows each account\'s share of the money', (
      t,
    ) async {
      final repo = _repo();
      repo.accounts = [
        Account(id: 'a1', name: 'Cash', type: 'Cash'),
        Account(id: 'a2', name: 'Bank', type: 'Bank'),
        Account(id: 'a3', name: 'Card', type: 'Card'),
      ];
      repo.balanceMap = {'a1': 75000, 'a2': 25000, 'a3': -5000};
      await _pump(t, const AccountsScreen(), repo);
      expect(t.takeException(), isNull);
      expect(find.text('Cash 75%'), findsOneWidget);
      expect(find.text('Bank 25%'), findsOneWidget);
      expect(find.textContaining('Card '), findsNothing); // owes, holds none
    });

    testWidgets('the shares follow the balances when the data changes', (
      t,
    ) async {
      final repo = _repo();
      repo.accounts = [
        Account(id: 'a1', name: 'Cash', type: 'Cash'),
        Account(id: 'a2', name: 'Bank', type: 'Bank'),
      ];
      repo.balanceMap = {'a1': 75000, 'a2': 25000};
      await _pump(t, const AccountsScreen(), repo);
      expect(find.text('Cash 75%'), findsOneWidget);
      repo.balanceMap = {'a1': 25000, 'a2': 75000};
      repo.notifyListeners(); // what every real write does
      await t.pumpAndSettle();
      expect(find.text('Cash 25%'), findsOneWidget);
      expect(find.text('Bank 75%'), findsOneWidget);
    });

    testWidgets('no money anywhere: no share bar, no crash', (t) async {
      await _pump(t, const AccountsScreen(), _repo());
      expect(t.takeException(), isNull);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('each section says what you can do: Add / Edit / New', (
      t,
    ) async {
      await _pump(t, const AccountsScreen(), _repo());
      expect(
        find.descendant(of: _addAccount, matching: find.text('Add')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _editCategories, matching: find.text('Edit')),
        findsOneWidget,
      );
      await _show(t, find.byKey(const Key('add-category-income')));
      expect(find.byKey(const Key('add-category-expense')), findsOneWidget);
      expect(find.byKey(const Key('add-category-income')), findsOneWidget);
    });

    testWidgets('the old "New account" button at the bottom is gone', (
      t,
    ) async {
      await _pump(t, const AccountsScreen(), _repo());
      expect(find.text('New account'), findsNothing);
    });

    testWidgets('every category is a tag, expense ones before income', (
      t,
    ) async {
      final repo = _repo();
      await _pump(t, const AccountsScreen(), repo);
      for (final c in repo.categories) {
        await _show(t, _chip(c.id));
        expect(_chip(c.id), findsOneWidget, reason: c.name);
      }
      expect(
        t.getTopLeft(_chip('e0')).dy,
        lessThan(t.getTopLeft(_chip('i1')).dy),
      );
    });
  });

  group('Accounts rows', () {
    Future<void> menu(WidgetTester t, String id, String item) async {
      await t.tap(find.byKey(Key('menu-$id')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(PopupMenuItem<String>, item));
      await t.pumpAndSettle();
    }

    testWidgets('a tap unfolds only that account\'s transactions', (t) async {
      final now = DateTime.now();
      await _pump(
        t,
        const AccountsScreen(),
        _repo(
          txs: [
            sampleTx('1', now, note: 'bus', accountId: 'a1'),
            sampleTx('2', now, note: 'rent', accountId: 'a2'),
          ],
        ),
      );
      await t.tap(_account('a2'));
      await t.pumpAndSettle();
      expect(find.text('rent'), findsOneWidget);
      expect(find.text('bus'), findsNothing);
      expect(find.text('Edit account'), findsNothing);
      await t.tap(find.byKey(const Key('expand-a2')));
      await t.pumpAndSettle();
      expect(find.text('rent'), findsNothing);
    });

    testWidgets('the menu edits', (t) async {
      await _pump(t, const AccountsScreen(), _repo());
      await menu(t, 'a2', 'Edit');
      expect(find.text('Edit account'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        'HDFC Savings',
      );
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.text('Edit account'), findsNothing);
    });

    testWidgets('delete asks first, and keeps an account in use', (t) async {
      final repo = _repo(txs: [sampleTx('1', DateTime.now(), accountId: 'a1')]);
      await _pump(t, const AccountsScreen(), repo);
      await menu(t, 'a2', 'Delete');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(repo.accounts, hasLength(2));
      await menu(t, 'a1', 'Delete');
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      expect(repo.accounts, hasLength(2));
      expect(find.textContaining('archive it instead'), findsOneWidget);
      await menu(t, 'a2', 'Delete');
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      expect(repo.accounts.single.id, 'a1');
    });

    testWidgets('Add opens the new-account sheet and the account is created', (
      t,
    ) async {
      final repo = _repo();
      await _pump(t, const AccountsScreen(), repo);
      await t.tap(_addAccount);
      await t.pumpAndSettle();
      expect(find.text('New account'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Axis Credit Card');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.accounts.any((a) => a.name == 'Axis Credit Card'), isTrue);
      expect(find.text('Axis Credit Card'), findsOneWidget);
    });
  });

  group('Edit mode for categories', () {
    testWidgets('outside edit mode, tapping a tag does nothing', (t) async {
      await _pump(t, const AccountsScreen(), _repo());
      await _show(t, _chip('e1'));
      await t.tap(_chip('e1'));
      await t.pumpAndSettle();
      expect(find.text('Edit category'), findsNothing);
      expect(_pencil(_chip('e1')), findsNothing);
    });

    testWidgets('Edit shows a pencil on the tags and a hint', (t) async {
      await _pump(t, const AccountsScreen(), _repo());
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      expect(
        find.descendant(of: _editCategories, matching: find.text('Done')),
        findsOneWidget,
      );
      expect(
        find.text('Tap a category to rename, recolour or delete it.'),
        findsOneWidget,
      );
      await _show(t, _chip('e1'));
      expect(_pencil(_chip('e1')), findsOneWidget);
      await _show(t, _chip('i1'));
      expect(_pencil(_chip('i1')), findsNothing);
      await t.tap(_editIncome);
      await t.pumpAndSettle();
      expect(_pencil(_chip('i1')), findsOneWidget);
    });

    testWidgets('Done leaves edit mode', (t) async {
      await _pump(t, const AccountsScreen(), _repo());
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      expect(_pencil(_chip('e1')), findsNothing);
      expect(
        find.descendant(of: _editCategories, matching: find.text('Edit')),
        findsOneWidget,
      );
    });

    testWidgets('in edit mode a tap opens the editor with the name filled in', (
      t,
    ) async {
      await _pump(t, const AccountsScreen(), _repo());
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      await _show(t, _chip('e1'));
      await t.tap(_chip('e1'));
      await t.pumpAndSettle();
      expect(find.text('Edit category'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Groceries',
      );
    });

    testWidgets('renaming a category updates its tag', (t) async {
      final repo = _repo();
      await _pump(t, const AccountsScreen(), repo);
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      await _show(t, _chip('e1'));
      await t.tap(_chip('e1'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Supermarket');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.category('e1')!.name, 'Supermarket');
      expect(
        find.descendant(of: _chip('e1'), matching: find.text('Supermarket')),
        findsOneWidget,
      );
    });

    testWidgets('the Add tags create categories without edit mode', (t) async {
      final repo = _repo();
      await _pump(t, const AccountsScreen(), repo);
      await _show(t, find.byKey(const Key('add-category-expense')));
      await t.tap(find.byKey(const Key('add-category-expense')));
      await t.pumpAndSettle();
      expect(find.text('New category'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Pets');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      final added = repo.categories.singleWhere((c) => c.name == 'Pets');
      expect(added.kind, TxType.expense);
      expect(added.isCustom, isTrue);
      await _show(t, find.byKey(const Key('add-category-income')));
      await t.tap(find.byKey(const Key('add-category-income')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Freelance');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(
        repo.categories.singleWhere((c) => c.name == 'Freelance').kind,
        TxType.income,
      );
    });

    testWidgets('an empty name is not saved', (t) async {
      final repo = _repo();
      final before = repo.categories.length;
      await _pump(t, const AccountsScreen(), repo);
      await _show(t, find.byKey(const Key('add-category-expense')));
      await t.tap(find.byKey(const Key('add-category-expense')));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.categories.length, before);
      expect(find.text('New category'), findsOneWidget);
    });

    testWidgets('an unused category can be deleted; one in use cannot', (
      t,
    ) async {
      final repo = _repo(
        txs: [sampleTx('1', DateTime(2026, 3, 1), categoryId: 'e0')],
      );
      await _pump(t, const AccountsScreen(), repo);
      await t.tap(_editCategories);
      await t.pumpAndSettle();
      await _show(t, _chip('e4'));
      await t.tap(_chip('e4')); // Fuel: unused
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(repo.category('e4'), isNull);
      expect(_chip('e4'), findsNothing);
      await t.scrollUntilVisible(_chip('e0'), -200, scrollable: _scrollable());
      await t.tap(_chip('e0')); // Food & Dining: in use
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(repo.category('e0'), isNotNull);
      expect(
        find.text('Category is in use — rename it instead.'),
        findsOneWidget,
      );
    });
  });

  group('Recurring expenses', () {
    testWidgets('open from the Accounts page and list rules like entries', (
      t,
    ) async {
      final repo = _repo();
      repo.recurring = [
        Recurring(
          id: 'r1',
          title: 'Rent',
          type: TxType.expense,
          amount: 1500000,
          accountId: 'a1',
          categoryId: 'e5',
          frequency: Frequency.monthly,
          nextDue: DateTime(2027, 1, 1),
          anchorDay: 1,
        ),
      ];
      await _pump(t, const AccountsScreen(), repo);
      await t.tap(find.byKey(const Key('recurring-row')));
      await t.pumpAndSettle();
      final rule = find.byKey(const Key('rule-r1'));
      expect(
        find.descendant(of: rule, matching: find.byType(IconBox)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rule, matching: find.text('₹15,000')),
        findsOneWidget,
      );
      await t.tap(rule);
      await t.pumpAndSettle();
      expect(find.text('Edit rule'), findsOneWidget);
    });
  });

  group('small phones and the More page', () {
    testWidgets(
      'both edit modes with many categories: no overflow, scrolls to the end',
      (t) async {
        final repo = _repo(extra: 25);
        await _pump(
          t,
          const AccountsScreen(),
          repo,
          size: const Size(360, 640),
        );
        await _show(t, _editCategories);
        await t.tap(_editCategories);
        await t.pumpAndSettle();
        await _show(t, _editIncome);
        await t.tap(_editIncome);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final last = repo.categories.where((c) => c.id.startsWith('x')).last;
        await t.scrollUntilVisible(
          _chip(last.id),
          -200,
          scrollable: _scrollable(),
        );
        expect(t.getRect(_chip(last.id)).right, lessThanOrEqualTo(360));
        expect(t.takeException(), isNull);
      },
    );

    testWidgets('the More page picks and remembers a colour theme', (t) async {
      await _pump(t, const MoreScreen(), _repo());
      final plum = find.byKey(const Key('palette-plum'));
      await t.scrollUntilVisible(plum, 200, scrollable: _scrollable());
      final tick = find.descendant(
        of: plum,
        matching: find.byIcon(Icons.check),
      );
      expect(tick, findsNothing);
      await t.tap(plum);
      await t.pumpAndSettle();
      expect(tick, findsOneWidget);
      expect((await Settings.load()).palette, 'plum');
    });

    testWidgets('the More page shows backup state and switches dark mode', (
      t,
    ) async {
      await _pump(t, const MoreScreen(), _repo());
      expect(find.text('Never'), findsOneWidget);
      expect(find.byKey(const Key('backup-button')), findsOneWidget);
      final dark = find.text('Dark');
      await t.scrollUntilVisible(dark, 200, scrollable: _scrollable());
      await t.tap(dark);
      await t.pumpAndSettle();
      expect((await Settings.load()).themeMode, ThemeMode.dark);
    });

    testWidgets('the More page warns when data has no backup', (t) async {
      final repo = _repo()..hasData = true;
      await _pump(t, const MoreScreen(), repo);
      expect(find.textContaining('exists only on this phone.'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });

    testWidgets('backup reminder can be weekly, 2 weeks or monthly', (t) async {
      await _pump(t, const BackupScreen(), _repo());
      final settings = await Settings.load();
      expect(settings.backupEvery, BackupEvery.weekly);
      for (final e in [BackupEvery.monthly, BackupEvery.biweekly]) {
        await t.ensureVisible(find.text(e.label));
        await t.tap(find.text(e.label));
        await t.pumpAndSettle();
        expect(settings.backupEvery, e);
        expect(find.textContaining('every ${e.days} days'), findsOneWidget);
      }
      await t.tap(find.byKey(const Key('backup-reminder')));
      await t.pumpAndSettle();
      expect(settings.backupReminder, isFalse);
      expect(find.byKey(const Key('backup-every')), findsNothing);
    });

    test('a backup is due after the chosen interval', () async {
      final tenDaysAgo = DateTime.now().subtract(const Duration(days: 10));
      SharedPreferences.setMockInitialValues({
        'last_backup': tenDaysAgo.millisecondsSinceEpoch,
      });
      final s = await Settings.load();
      expect(s.backupDue(true), isTrue); // weekly by default
      await s.setBackupEvery(BackupEvery.biweekly);
      expect(s.backupDue(true), isFalse);
    });

    testWidgets('the More page no longer has a Categories row', (t) async {
      await _pump(t, const MoreScreen(), _repo());
      expect(find.text('Categories'), findsNothing);
      expect(find.byIcon(Icons.category), findsNothing);
      // its other rows are still there
      expect(find.text('Recurring expenses'), findsNothing); // on Accounts
      expect(find.text('Backup & restore'), findsOneWidget);
    });
  });
}
