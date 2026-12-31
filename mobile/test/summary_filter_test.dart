import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/screens/summary_screen.dart';
import 'package:meowth/widgets/transaction_card.dart';

Map<String, dynamic> _txn(int id, String merchant, num amount, String currency,
        [Map<String, num> other = const {}]) =>
    {
      'id': id,
      'source': 'manual',
      'merchant': merchant,
      'amount': amount,
      'currency': currency,
      'other_amounts': [
        for (final e in other.entries) {'currency': e.key, 'amount': e.value},
      ],
      'transaction_date': '2026-12-01',
      'type': 'expense',
      'items': [],
    };

// As the server sends them: newest first.
final _transactions = [
  _txn(1, 'Carrefour', 80, 'AED'),
  _txn(2, 'Warung', 225000, 'IDR', {'AED': 50}),
  _txn(3, 'Airport', 50, 'AED', {'USD': 13.61}),
  _txn(4, 'Netflix', 16, 'USD'),
  _txn(5, 'Cafe', 80, 'AED'),
];

void main() {
  // Opens the summary and runs [body] against it.
  Future<void> show(
    WidgetTester tester,
    Future<void> Function() body, {
    double width = 800,
    List<Map<String, dynamic>>? transactions,
  }) async {
    tester.view.physicalSize = Size(width, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: SummaryScreen()));
      await tester.pumpAndSettle();
      await body();
    }, () => MockClient((req) async {
          final Object reply = switch (req.url.path) {
            '/transactions/summary' => {'from': '2026-12-01', 'to': '2026-12-31', 'total': 0},
            '/transactions' => {'items': transactions ?? _transactions, 'has_more': false},
            _ => [],
          };
          return http.Response(jsonEncode(reply), 200);
        }));
  }

  List<String?> shown(WidgetTester tester) => tester
      .widgetList<TransactionCard>(find.byType(TransactionCard))
      .map((c) => c.transaction.merchant)
      .toList();

  Future<void> choose(WidgetTester tester, String control, String option) async {
    await tester.tap(find.byKey(Key(control)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
  }

  testWidgets('sorts by the primary amount, ties staying newest first', (tester) async {
    await show(tester, () async {
      expect(shown(tester), ['Carrefour', 'Warung', 'Airport', 'Netflix', 'Cafe']);

      await choose(tester, 'list-sort', 'Highest amount');
      expect(shown(tester), ['Warung', 'Carrefour', 'Cafe', 'Airport', 'Netflix']);

      await choose(tester, 'list-sort', 'Lowest amount');
      expect(shown(tester), ['Netflix', 'Airport', 'Carrefour', 'Cafe', 'Warung']);

      await choose(tester, 'list-sort', 'Newest');
      expect(shown(tester), ['Carrefour', 'Warung', 'Airport', 'Netflix', 'Cafe']);
    });
  });

  testWidgets('a currency filter matches the primary or another amount', (tester) async {
    await show(tester, () async {
      await choose(tester, 'currency-filter', 'USD');
      expect(shown(tester), ['Airport', 'Netflix']);

      await choose(tester, 'currency-filter', 'IDR');
      expect(shown(tester), ['Warung']);

      await choose(tester, 'currency-filter', 'AED');
      expect(shown(tester), ['Carrefour', 'Warung', 'Airport', 'Cafe']);

      await choose(tester, 'currency-filter', 'All currencies');
      expect(shown(tester), hasLength(5));
    });
  });

  testWidgets('offers only the currencies present', (tester) async {
    await show(tester, () async {
      final filter = tester.widget<DropdownButton<String?>>(find.byKey(const Key('currency-filter')));
      expect(filter.items!.map((i) => i.value), [null, 'AED', 'IDR', 'USD']);
    });
  });

  testWidgets('filter, sort and search work together', (tester) async {
    await show(tester, () async {
      await choose(tester, 'currency-filter', 'AED');
      await choose(tester, 'list-sort', 'Lowest amount');
      expect(shown(tester), ['Airport', 'Carrefour', 'Cafe', 'Warung']);

      await tester.enterText(find.byType(TextField), '80');
      await tester.pumpAndSettle();
      expect(shown(tester), ['Carrefour', 'Cafe']);
    });
  });

  // No cards here: the test font is far wider than a real one, which makes
  // the existing transaction card overflow at this width.
  testWidgets('the two controls fit a narrow phone', (tester) async {
    await show(tester, () async {
      await choose(tester, 'list-sort', 'Highest amount');
      expect(tester.takeException(), isNull);
    }, width: 360, transactions: const []);
  });
}
