import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:silentwallet/core/budget.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/core/repo.dart';
import 'package:silentwallet/screens/budgets_screen.dart';
import 'package:silentwallet/services/settings.dart';
import 'package:silentwallet/theme.dart';

import 'test_support.dart';

BudgetMonth _month(
  String month, {
  int amount = 1000,
  String? note,
  bool feeds = true,
  bool estimated = false,
}) => BudgetMonth(
  budgetId: '${note ?? 'all'}-$month',
  month: month,
  note: note,
  name: note ?? 'Overall',
  amount: amount,
  feeds: feeds,
  estimated: estimated,
);

Goal _goal(int saved, {bool broken = false, DateTime? by}) => Goal(
  id: 'g$saved$broken',
  name: 'Bike',
  target: 120000,
  saved: saved,
  targetDate: by,
  color: 0xFF64B5F6,
  brokenAt: broken ? DateTime(2027) : null,
);

void main() {
  final today = DateTime(2027, 3, 10);

  test('leftover: over budget counts nothing, overall caps the picks', () {
    final tea = [sampleTx('1', DateTime(2027, 2, 1), note: 'tea', paise: 1500)];
    expect(monthLeftover([_month('2027-02', note: 'tea')], tea), 0);
    expect(monthLeftover([_month('2027-02', note: 'bus')], tea), 1000);
    expect(
      monthLeftover([
        _month('2027-02', amount: 1800, feeds: false),
        _month('2027-02', note: 'bus'),
      ], tea),
      300, // only 300 of the whole month was left
    );
  });

  test('pot: ended real months, less what goals hold', () {
    final saved = leftovers(
      [
        _month('2027-01', estimated: true),
        _month('2027-02'),
        _month('2027-03'), // still running
      ],
      const [],
      today,
    );
    expect(saved, {'2027-02': 1000});
    expect(unsavedPot(saved, [_goal(100), _goal(200, broken: true)]), 700);
    expect(unsavedPot(saved, [_goal(5000)]), 0);
  });

  test('per month needed', () {
    expect(perMonthFor(_goal(0), today), isNull);
    expect(perMonthFor(_goal(20000, by: DateTime(2027, 6, 1)), today), 33400);
    expect(perMonthFor(_goal(20000, by: DateTime(2027, 3, 30)), today), 100000);
    expect(perMonthFor(_goal(20000, by: DateTime(2026, 1, 1)), today), 100000);
  });

  test('linked moves: capped, overall last, closed goals get nothing', () {
    Budget linked(String? note, String goal) => Budget(
      id: '${note ?? 'all'}-2027-02',
      note: note,
      amount: 0,
      goalId: goal,
    );
    final full = _goal(119500); // needs 500 more
    final broken = _goal(0, broken: true);
    List<int> move(
      List<BudgetMonth> rows,
      List<Budget> budgets, [
      int available = 100000,
    ]) => [
      for (final m in linkedMoves(
        rows,
        budgets,
        [full, broken],
        const [],
        available,
      ))
        m.amount,
    ];
    final tea = _month('2027-02', note: 'tea', amount: 400);
    final bus = _month('2027-02', note: 'bus', amount: 400);
    final two = [linked('tea', full.id), linked('bus', full.id)];
    expect(move([tea, bus], two), [400, 100]); // the goal fills up
    expect(move([tea, bus], two, 250), [250]);
    expect(move([tea], [linked('tea', broken.id)]), isEmpty);
    expect(move([tea], [linked('tea', 'gone')]), isEmpty);
    expect(
      move(
        [_month('2027-02', note: 'tea', estimated: true)],
        [linked('tea', full.id)],
      ),
      isEmpty,
    );
    final all = _month('2027-02', amount: 300);
    expect(
      linkedMoves(
        [all, tea],
        [linked(null, full.id), linked('tea', full.id)],
        [full],
        const [],
        450,
      ).map((m) => (m.row.note, m.amount)),
      [('tea', 400), (null, 50)],
    );
  });

  test('unsaved by budget adds up to the pot', () {
    final rows = [
      _month('2027-02', amount: 900, feeds: false), // overall caps at 900
      _month('2027-02', note: 'tea', amount: 600),
      _month('2027-02', note: 'bus', amount: 600),
    ];
    Budget budget(BudgetMonth r, [String? goal]) =>
        Budget(id: r.budgetId, note: r.note, amount: r.amount, goalId: goal);
    final budgets = [
      budget(rows[0]),
      budget(rows[1], 'g200false'),
      budget(rows[2]),
    ];
    Map<String, int> unsaved(
      List<Goal> goals, [
      List<GoalSource> sources = const [],
      List<Tx> txs = const [],
    ]) => unsavedByBudget(rows, txs, goals, budgets, sources, today);
    final tea = rows[1].budgetId, bus = rows[2].budgetId;

    // fixed order, narrower budgets first: bus, then tea
    expect(unsaved([]), {bus: 600, tea: 300});
    // not recorded: charged to the linked budget first
    expect(unsaved([_goal(10000)]), isEmpty);
    expect(unsaved([_goal(200)]), {bus: 600, tea: 100});
    final goal = _goal(10000)..saved = 250;
    expect(unsaved([goal], [(goalId: goal.id, budgetId: bus, amount: 250)]), {
      bus: 350,
      tea: 300,
    });
    // a late entry leaves less than was taken
    final late = [sampleTx('1', DateTime(2027, 2, 2), note: 'bus', paise: 600)];
    final left = unsaved(
      [goal],
      [(goalId: goal.id, budgetId: bus, amount: 250)],
      late,
    );
    expect(
      left.values.fold(0, (a, b) => a + b),
      unsavedPot(leftovers(rows, late, today), [goal]),
    );
  });

  test('a linked move never takes money already added', () {
    final tea = _month('2027-02', note: 'tea', amount: 400);
    final goal = _goal(0);
    final moves = linkedMoves(
      [tea],
      [Budget(id: tea.budgetId, note: 'tea', amount: 400, goalId: goal.id)],
      [goal],
      const [],
      1000,
      {tea.budgetId: 150},
    );
    expect(moves.single.amount, 150);
  });

  test('money drawn for goals takes each link first', () {
    Budget b(String id, [String? goal]) =>
        Budget(id: id, note: id, amount: 1, goalId: goal);
    expect(
      drawFrom({'x': 300, 'y': 300}, {'free': 200, 'ofY': 300, 'ofX': 100}, [
        b('ofX', 'x'),
        b('ofY', 'y'),
        b('free'),
      ]),
      [
        (goalId: 'x', budgetId: 'ofX', amount: 100),
        (goalId: 'y', budgetId: 'ofY', amount: 300),
        (goalId: 'x', budgetId: 'free', amount: 200),
      ],
    );
  });

  test('counting again never drops a budget already counted', () {
    final rows = [
      _month('2027-02', note: 'tea'),
      _month('2027-02', note: 'bus', feeds: false),
    ];
    final after = counted(rows, [
      Budget(id: rows[0].budgetId, amount: 1), // now set to Nothing
      Budget(id: rows[1].budgetId, amount: 1, feeds: true),
    ]);
    expect(after.map((r) => r.feeds), [true, true]);
  });

  FakeRepo repo() {
    final now = DateTime.now();
    final last = monthKey(DateTime(now.year, now.month - 1));
    return FakeRepo()
      ..categories = sampleCategories()
      ..budgets = [Budget(id: 'b', amount: 50000, feeds: true)]
      ..budgetMonths = [_month(last, amount: 50000)];
  }

  Future<void> pump(
    WidgetTester tester,
    FakeRepo r, {
    Size size = const Size(360, 800),
    double scale = 1,
    Settings? settings,
  }) async {
    await loadAppFonts();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget app = MaterialApp(
      theme: buildTheme(Brightness.light, 'green'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const Scaffold(body: BudgetsScreen()),
    );
    if (settings != null) {
      app = ChangeNotifierProvider.value(value: settings, child: app);
    }
    await tester.pumpWidget(
      ChangeNotifierProvider<Repo>.value(value: r, child: app),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the three views fit a narrow phone with large text', (t) async {
    await pump(t, repo(), scale: 1.6);
    expect(find.byKey(const Key('month-card')), findsOneWidget);
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    expect(find.textContaining('for e-Gullak'), findsOneWidget);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pot-card')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('make a goal, then add last month\'s leftover to it', (t) async {
    final r = repo();
    await pump(t, r, size: const Size(360, 640));
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.tap(find.text('Create goal'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('goal-name')), 'Bike');
    await t.enterText(find.byKey(const Key('goal-target')), '2,000');
    await t.pumpAndSettle(); // the typed field scrolls itself first
    await t.ensureVisible(find.byKey(const Key('goal-save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('goal-save')));
    await t.pumpAndSettle();
    expect(r.goals.single.target, 200000);

    await t.tap(find.byKey(const Key('month-save')));
    await t.pumpAndSettle();
    final field = find.byKey(Key('amount-${r.goals.single.id}'));
    await t.enterText(field, '600'); // only 500 was left
    await t.pumpAndSettle(); // the typed field scrolls itself first
    await t.ensureVisible(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    expect(r.goals.single.saved, 0);
    await t.enterText(field, '200');
    await t.pumpAndSettle(); // the typed field scrolls itself first
    await t.ensureVisible(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    expect(r.goals.single.saved, 20000);
    expect(t.takeException(), isNull);
  });

  testWidgets('a budget switched on later can be added to a past month', (
    t,
  ) async {
    final r = repo();
    final row = r.budgetMonths.single;
    r.budgetMonths = [
      BudgetMonth.fromMap({...row.toMap(), 'feeds': 0}),
    ];
    r.budgets = [Budget(id: row.budgetId, amount: 50000, feeds: true)];
    await pump(t, r, size: const Size(360, 800), scale: 1.6);
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.byType(ExpansionTile));
    await t.pumpAndSettle();
    final button = find.byKey(Key('count-${row.month}'));
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    expect(find.text('Count left-out budgets'), findsOneWidget);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.textContaining('₹500 more goes to e-Gullak'), findsOneWidget);
    await t.tap(find.text('Count'));
    await t.pumpAndSettle();
    expect(r.budgetMonths.single.feeds, isTrue);
    expect(button, findsNothing);
    expect(t.takeException(), isNull);

    // left out again, but spent to the limit: nothing to add, so no button
    r.txs = [sampleTx('1', monthOf(row.month), paise: row.amount)];
    r.budgetMonths = [
      BudgetMonth.fromMap({...row.toMap(), 'feeds': 0}),
    ];
    r.notifyListeners();
    await t.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets('counting an estimated month fills the pot', (t) async {
    final r = repo();
    final month = r.budgetMonths.single.month;
    r.budgets = [Budget(id: r.budgetMonths.single.budgetId, amount: 50000)];
    r.budgetMonths = [
      BudgetMonth.fromMap({
        ...r.budgetMonths.single.toMap(),
        'estimated': 1,
        'feeds': 0,
      }),
    ];
    await pump(t, r);
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.byType(ExpansionTile));
    await t.pumpAndSettle();

    // no budget feeds yet: nothing changes
    await t.tap(find.byKey(Key('count-$month')));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(r.budgetMonths.single.estimated, isTrue);

    r.budgets.single.feeds = true;
    await t.pump(const Duration(seconds: 5)); // the message goes away
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('count-$month')));
    await t.pumpAndSettle();
    expect(find.textContaining('₹500 goes to e-Gullak'), findsOneWidget);
    await t.tap(find.text('Count'));
    await t.pumpAndSettle();
    expect(r.budgetMonths.single.estimated, isFalse);
    expect(find.text('₹500 for e-Gullak'), findsOneWidget);
    expect(find.byKey(Key('count-$month')), findsNothing);
  });

  testWidgets('Later hides the month card and it stays hidden', (t) async {
    final r = repo();
    await pump(t, r);
    await t.tap(find.byKey(const Key('month-later')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('month-card')), findsNothing);
    r.notifyListeners();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('month-card')), findsNothing);
  });

  testWidgets('an overdue goal says what is left, not per month', (t) async {
    final r = repo()..goals = [_goal(20000, by: DateTime(2020))];
    await pump(t, r);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    expect(find.textContaining('₹1,000 to go · due'), findsOneWidget);
    expect(find.textContaining('a month'), findsNothing);
  });

  testWidgets('take out lowers the goal; a failed save can be retried', (
    t,
  ) async {
    final r = repo()..goals = [_goal(10000)];
    await pump(t, r);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('goal-menu-${r.goals.single.id}')));
    await t.pumpAndSettle();
    await t.tap(find.text('Take out'));
    await t.pumpAndSettle();
    final field = find.byKey(Key('amount-${r.goals.single.id}'));
    final save = find.byKey(const Key('amount-save'));

    await t.enterText(field, '101'); // only 100 is in it
    await t.tap(save);
    await t.pumpAndSettle();
    expect(find.textContaining('is there'), findsOneWidget);
    expect(r.goals.single.saved, 10000);

    await t.enterText(field, '40');
    await t.pump(); // the button wakes up
    r.failNext = true;
    await t.tap(save);
    await t.pumpAndSettle();
    expect(find.text('Could not save.'), findsOneWidget);
    await t.tap(save);
    await t.pumpAndSettle();
    expect(r.goals.single.saved, 6000);
  });

  testWidgets('a past month\'s budget opens onto its expenses', (t) async {
    final r = repo();
    final now = DateTime.now();
    r.txs = [
      sampleTx('1', DateTime(now.year, now.month - 1, 5), note: 'rent paid'),
    ];
    await pump(t, r);
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.byType(ExpansionTile));
    await t.pumpAndSettle();
    expect(find.textContaining('rent paid'), findsNothing);
    final id = r.budgetMonths.single.budgetId;
    await t.tap(find.byKey(Key('expand-$id')));
    await t.pumpAndSettle();
    expect(find.textContaining('rent paid'), findsOneWidget);
    // a past month cannot be edited from here
    expect(find.byKey(Key('menu-$id')), findsNothing);
  });

  testWidgets('a linked budget moves its leftover in one tap', (t) async {
    final r = repo()
      ..goals = [
        Goal(id: 'g', name: 'Paddle', target: 120000, color: 0xFF64B5F6),
      ];
    r.budgets = [
      Budget(
        id: r.budgetMonths.single.budgetId,
        amount: 50000,
        feeds: true,
        goalId: 'g',
      ),
    ];
    r.failNext = true;
    await pump(t, r, scale: 1.6);
    expect(find.text('₹500 from Overall to Paddle'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('month-move')));
    await t.tap(find.byKey(const Key('month-move')));
    await t.pumpAndSettle();
    expect(r.goals.single.saved, 0);
    await t.tap(find.byKey(const Key('month-move')));
    await t.tap(find.byKey(const Key('month-move')));
    await t.pumpAndSettle();
    expect(r.goals.single.saved, 50000);
    expect(find.byKey(const Key('month-card')), findsNothing);
  });

  testWidgets('the editor links a budget to a goal', (t) async {
    final r = repo()
      ..goals = [
        Goal(id: 'g', name: 'Paddle', target: 120000, color: 0xFF64B5F6),
      ];
    await pump(t, r);
    await t.tap(find.text('Overall budget'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('budget-leftover')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('budget-leftover')));
    await t.pumpAndSettle();
    await t.tap(find.text('Paddle').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(r.budgets.single.goalId, 'g');
    expect(r.budgets.single.feeds, isTrue);
  });

  testWidgets('a month handled before database 8 stays hidden', (t) async {
    final r = repo();
    SharedPreferences.setMockInitialValues({
      'gullak_done': r.budgetMonths.single.month,
    });
    await pump(t, r, settings: await Settings.load());
    expect(find.byKey(const Key('month-card')), findsNothing);
  });

  testWidgets('editing keeps the link; a broken goal is dropped', (t) async {
    final r = repo()
      ..goals = [
        Goal(id: 'g', name: 'Paddle', target: 120000, color: 0xFF64B5F6),
      ];
    r.budgets = [Budget(id: 'b', amount: 50000, feeds: true, goalId: 'g')];
    await pump(t, r);
    Future<void> raiseAndSave() async {
      await t.tap(find.text('Overall budget'));
      await t.pumpAndSettle();
      for (final key in ['limit-plus', 'budget-save']) {
        await t.ensureVisible(find.byKey(Key(key)));
        await t.pumpAndSettle();
        await t.tap(find.byKey(Key(key)));
        await t.pumpAndSettle();
      }
    }

    await raiseAndSave();
    expect(r.budgets.single.amount, 60000);
    expect(r.budgets.single.goalId, 'g');
    r.goals.single.brokenAt = DateTime.now();
    await raiseAndSave();
    expect(r.budgets.single.goalId, isNull);
    expect(r.budgets.single.feeds, isTrue);
  });

  testWidgets('the overlap warning explains itself', (t) async {
    final r = repo()..budgets = [Budget(id: 'b', note: 'tea', amount: 50000)];
    await pump(t, r, size: const Size(360, 640), scale: 1.6);
    await t.tap(find.byType(PopupMenuButton<String>).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Edit').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('overlap-info')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('overlap-info')));
    await t.pumpAndSettle();
    expect(find.textContaining('saved at most ₹1,600'), findsOneWidget);
    await t.tap(find.text('Got it'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budget-save')), findsOneWidget);
  });

  testWidgets('add money is filled in from the linked budget', (t) async {
    final r = repo()
      ..goals = [
        Goal(id: 'g', name: 'Paddle', target: 30000, color: 0xFF64B5F6),
      ];
    final id = r.budgetMonths.single.budgetId;
    r.budgets = [Budget(id: id, amount: 50000, feeds: true, goalId: 'g')];
    await pump(t, r, size: const Size(360, 640), scale: 1.6);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    expect(find.byKey(Key('source-$id')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('goal-add-g')));
    await t.pumpAndSettle();
    expect(find.text('₹500 from Overall'), findsOneWidget);
    await t.tap(find.byKey(const Key('goal-add-g')));
    await t.pumpAndSettle();
    final field = find.byKey(Key('from-$id'));
    String typed() => t
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .controller
        .text;
    expect(typed(), '300'); // no more than the goal needs
    Finder total(String text) => find.descendant(
      of: find.byKey(const Key('amount-total')),
      matching: find.textContaining(text),
    );
    expect(total('Paddle will have ₹300 of ₹300'), findsOneWidget);
    await t.ensureVisible(find.byKey(Key('all-$id')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('all-$id')));
    await t.pumpAndSettle();
    expect(typed(), '500');
    expect(total('Paddle will have ₹500'), findsOneWidget);

    Future<void> save() async {
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('amount-save')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('amount-save')));
      await t.pumpAndSettle();
    }

    await t.enterText(field, '501');
    await save();
    expect(find.textContaining('is there from Overall'), findsOneWidget);
    await t.enterText(field, '200');
    r.failNext = true;
    await save();
    expect(find.text('Could not save.'), findsOneWidget);
    await save();
    expect(r.goals.single.saved, 20000);
    expect(r.goalSources.single, (goalId: 'g', budgetId: id, amount: 20000));
    expect(t.takeException(), isNull);
  });

  testWidgets('the linked budget comes first, blank fields add nothing', (
    t,
  ) async {
    final month = repo().budgetMonths.single.month;
    final r = repo()
      ..goals = [
        Goal(id: 'g', name: 'Paddle', target: 400000, color: 0xFF64B5F6),
      ]
      ..budgetMonths = [
        for (final (id, note) in [('a', 'tea'), ('z', 'pickleball')])
          BudgetMonth(
            budgetId: id,
            month: month,
            note: note,
            name: note,
            amount: 50000,
            feeds: true,
          ),
      ];
    r.budgets = [
      Budget(id: 'a', note: 'tea', amount: 50000, feeds: true),
      Budget(
        id: 'z',
        note: 'pickleball',
        amount: 50000,
        feeds: true,
        goalId: 'g',
      ),
    ];
    await pump(t, r);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('goal-add-g')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('goal-add-g')));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.byKey(const Key('from-z'))).dy,
      lessThan(t.getTopLeft(find.byKey(const Key('from-a'))).dy),
    );
    await t.tap(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    expect(r.goalSources, [(goalId: 'g', budgetId: 'z', amount: 50000)]);
  });

  testWidgets('goal rows share the pot; the total stays above the keyboard', (
    t,
  ) async {
    final r = repo()
      ..goals = [
        for (final (id, name) in [
          ('a', 'Bike'),
          ('b', 'Paddle'),
          ('c', 'Trip'),
        ])
          Goal(id: id, name: name, target: 100000, color: 0xFF64B5F6),
      ];
    await pump(t, r);
    await t.tap(find.byKey(const Key('month-save')));
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pumpAndSettle();
    expect(find.text('₹1,000 to go'), findsNWidgets(3));
    expect(
      t.getBottomLeft(find.byKey(const Key('amount-save'))).dy,
      lessThanOrEqualTo(500),
    );

    await t.enterText(find.byKey(const Key('amount-a')), '200');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('all-b')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('all-b')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('amount-save')));
    await t.pumpAndSettle();
    expect([for (final g in r.goals) g.saved], [20000, 30000, 0]);
    expect(t.takeException(), isNull);
  });

  testWidgets('the today mark shows only once something is spent', (t) async {
    final r = repo()..budgetMonths = [];
    await pump(t, r);
    expect(find.byKey(const Key('today-mark')), findsNothing);
    r.txs = [sampleTx('1', DateTime.now())];
    r.budgets = [Budget(id: 'b', amount: 50000)];
    r.notifyListeners();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('today-mark')), findsOneWidget);
  });

  testWidgets('no Count button once the month\'s budgets are gone', (t) async {
    final r = repo();
    r.budgetMonths = [
      BudgetMonth.fromMap({...r.budgetMonths.single.toMap(), 'estimated': 1}),
    ];
    r.budgets = [];
    await pump(t, r);
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.byType(ExpansionTile));
    await t.pumpAndSettle();
    expect(find.text('Count this month'), findsNothing);
  });

  testWidgets('breaking a gullak moves it to Finished', (t) async {
    final r = repo()..goals = [_goal(10000)];
    await pump(t, r);
    await t.tap(find.text('e-Gullak'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('goal-menu-${r.goals.single.id}')));
    await t.pumpAndSettle();
    await t.tap(find.text('Break gullak'));
    await t.pumpAndSettle();
    await t.tap(find.text('Break'));
    await t.pumpAndSettle();
    expect(r.goals.single.brokenAt, isNotNull);
    expect(find.text('Finished'), findsOneWidget);
  });
}
