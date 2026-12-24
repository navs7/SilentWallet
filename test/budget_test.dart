import 'package:flutter_test/flutter_test.dart';
import 'package:silentwallet/core/budget.dart';
import 'package:silentwallet/core/models.dart';
import 'package:silentwallet/services/budget_alerts.dart';

import 'test_support.dart';

final _today = DateTime(2026, 6, 15);

Budget _b({String? category, String? note, int amount = 100000}) =>
    Budget(id: 'b', categoryId: category, note: note, amount: amount);

void main() {
  test('note budgets match inside the note, ignoring case', () {
    final txs = [
      sampleTx('1', _today, note: 'SWIGGY dinner', paise: 100),
      sampleTx('2', _today, note: 'lunch via swiggy', paise: 200),
      sampleTx('3', _today, note: 'groceries', paise: 400),
      Tx(
        id: '4',
        type: TxType.income,
        amount: 800,
        accountId: 'a1',
        note: 'Swiggy refund',
        date: _today,
      ),
    ];
    expect(spentOn(_b(note: ' Swiggy '), txs), 300);
    expect(spentOn(_b(), txs), 700); // overall: every expense
    expect(spentOn(_b(), txs, excludeId: '1'), 600);
  });

  test('levels start exactly at 80% and 100%', () {
    expect(budgetLevel(7999, 10000), 0);
    expect(budgetLevel(8000, 10000), 80);
    expect(budgetLevel(9999, 10000), 80);
    expect(budgetLevel(10000, 10000), 100);
  });

  test('safe per day counts today, and is never negative', () {
    expect(safePerDay(3000, 0, DateTime(2026, 6, 30)), 3000);
    expect(safePerDay(3000, 0, DateTime(2026, 6, 1)), 100);
    expect(safePerDay(3000, 5000, _today), 0);
  });

  test('suggestion averages only the months there is history for', () {
    final b = _b(category: 'e0');
    Tx t(int month, int paise) => sampleTx(
      '$month',
      DateTime(2026, month, 10),
      paise: paise,
      categoryId: 'e0',
    );
    // history starts in April: April and May, June (current) left out
    expect(
      suggestLimit(b, [t(4, 100000), t(5, 50100), t(6, 9)], _today),
      80000,
    );
    expect(suggestLimit(b, [t(6, 100000)], _today), isNull);
    expect(suggestLimit(b, [], _today), isNull);
  });

  test('each level is announced once a month', () async {
    final repo = FakeRepo(txs: [sampleTx('1', _today, paise: 85000)]);
    repo.budgets = [_b()];
    final shown = <String>[];
    var now = _today;
    final alerts = BudgetAlerts(
      repo,
      show: (_, body) async => shown.add(body),
      clock: () => now,
    );

    await alerts.check();
    await alerts.check();
    expect(shown, ['Your monthly budget is more than 80% used.']);

    repo.txs = [...repo.txs, sampleTx('2', _today, paise: 20000)];
    await alerts.check();
    await alerts.check();
    expect(shown.last, 'Your monthly budget is used up for this month.');
    expect(shown.length, 2);

    now = DateTime(2026, 7, 15); // a new month starts again
    repo.txs = [sampleTx('3', now, paise: 100000)];
    await alerts.check();
    expect(shown.length, 3);
  });
}
