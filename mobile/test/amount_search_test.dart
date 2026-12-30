import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/screens/summary_screen.dart';
import 'package:meowth/utils/number_format.dart';
import 'package:meowth/widgets/transaction_card.dart';

void main() {
  test('a number matches exactly that amount', () {
    bool matches(String q, double amount) => amountMatcher(q)!(amount);

    expect(matches('45', 45), isTrue);
    expect([44.99, 45.5, 45.99, 46.0, 145.0, 4.5].any((a) => matches('45', a)), isFalse);
    expect(matches('45.', 45), isTrue);
    expect(matches('45.00', 45), isTrue);
    expect(matches('45.5', 45.5), isTrue);
    expect(matches('45.50', 45.5), isTrue);
    expect(matches('45.5', 45.55), isFalse);
    expect(matches(' 1,500 ', 1500), isTrue);
    // Float rounding doesn't stop a match.
    expect(matches('0.3', 0.1 + 0.2), isTrue);

    for (final q in ['', 'ikea', 'AED 45', '-45', '4e1', '.5', '45.5.1']) {
      expect(amountMatcher(q), isNull, reason: q);
    }
  });

  testWidgets('the summary search finds transactions by amount', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Map<String, dynamic> txn(int id, String merchant, num amount, [List<Map<String, dynamic>> other = const []]) => {
          'id': id,
          'source': 'manual',
          'merchant': merchant,
          'amount': amount,
          'currency': 'AED',
          'other_amounts': other,
          'transaction_date': '2026-12-01',
          'type': 'expense',
          'items': [],
        };

    Future<http.Response> handle(http.Request req) async {
      final body = switch (req.url.path) {
        '/transactions/summary' => {'from': '2026-12-01', 'to': '2026-12-31', 'total': 0},
        '/transactions' => {
            'items': [
              txn(1, 'Carrefour', 45.5),
              txn(4, 'Spinneys', 45),
              txn(2, 'Ikea', 1500),
              txn(3, 'Airport', 50, [
                {'currency': 'USD', 'amount': 13.61}
              ]),
            ],
            'has_more': false,
          },
        _ => [],
      };
      return http.Response(jsonEncode(body), 200);
    }

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: SummaryScreen()));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionCard), findsNWidgets(4));

      Future<void> expectFound(String query, List<String> merchants) async {
        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        final shown = tester
            .widgetList<TransactionCard>(find.byType(TransactionCard))
            .map((c) => c.transaction.merchant);
        expect(shown, merchants, reason: query);
      }

      await expectFound('45', ['Spinneys']);
      await expectFound('45.5', ['Carrefour']);
      await expectFound('1,500', ['Ikea']);
      // Its own total, or the one in another currency.
      await expectFound('50', ['Airport']);
      await expectFound('13.61', ['Airport']);
      await expectFound('13', []);
      await expectFound('999', []);
      await expectFound('ike', ['Ikea']);
    }, () => MockClient(handle));
  });
}
