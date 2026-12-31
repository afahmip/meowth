import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/screens/summary_screen.dart';

Map<String, dynamic> _txn(
  int id,
  num amount,
  String currency, {
  Map<String, num> other = const {},
  int? category,
  String type = 'expense',
  List<(num, int)> items = const [],
}) =>
    {
      'id': id,
      'source': 'manual',
      'merchant': 'Shop $id',
      'amount': amount,
      'currency': currency,
      'other_amounts': [
        for (final e in other.entries) {'currency': e.key, 'amount': e.value},
      ],
      'category_id': category,
      'transaction_date': '2026-12-01',
      'type': type,
      'items': [
        for (final (i, (price, itemCategory)) in items.indexed)
          {'id': id * 100 + i, 'description': 'Item', 'amount': price, 'category_id': itemCategory},
      ],
    };

const _food = 1;
const _travel = 2;

final _transactions = [
  _txn(1, 80, 'AED', category: _food),
  _txn(2, 225000, 'IDR', other: {'AED': 50}, category: _travel, items: [(150000, _food), (75000, _travel)]),
  _txn(3, 50, 'AED', other: {'USD': 13.61}, category: _food),
  _txn(4, 16, 'USD', category: _travel),
  _txn(5, 1000, 'AED', type: 'income'),
];

Map<String, dynamic> _category(int id, String name) =>
    {'category_id': id, 'category_name': name, 'total': 1, 'percentage': 50, 'amounts': []};

void main() {
  // The offsets the transaction list was asked for.
  final offsets = <String?>[];
  setUp(offsets.clear);

  Future<void> show(
    WidgetTester tester,
    Future<void> Function() body, {
    List<List<Map<String, dynamic>>>? pages,
  }) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final served = pages ?? [_transactions];

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: SummaryScreen()));
      await tester.pumpAndSettle();
      await body();
    }, () => MockClient((req) async {
          Object reply = [];
          if (req.url.path == '/transactions/summary') {
            reply = {
              'from': '2026-12-01',
              'to': '2026-12-31',
              'mode': req.url.queryParameters['mode'],
              'total': 225146,
              'totals': [
                {'currency': 'IDR', 'total': 225000},
                {'currency': 'AED', 'total': 130},
                {'currency': 'USD', 'total': 16},
              ],
              'categories': [_category(_food, 'Food'), _category(_travel, 'Travel')],
            };
          } else if (req.url.path == '/transactions') {
            final offset = req.url.queryParameters['offset']!;
            offsets.add(offset);
            // The page that starts at this offset.
            var page = 0;
            for (var start = 0; start < int.parse(offset); page++) {
              start += served[page].length;
            }
            reply = {'items': served[page], 'has_more': page < served.length - 1};
          }
          return http.Response(jsonEncode(reply), 200);
        }));
  }

  Future<void> sumIn(WidgetTester tester, String option) async {
    await tester.tap(find.byKey(const Key('sum-currency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
  }

  testWidgets('starts on the totals per original currency', (tester) async {
    await show(tester, () async {
      expect(find.text('IDR 225,000 + AED 130 + USD 16 spent'), findsOneWidget);
      expect(find.textContaining('not counted'), findsNothing);
    });
  });

  testWidgets('sums primary and other amounts in the picked currency', (tester) async {
    await show(tester, () async {
      await sumIn(tester, 'Sum: AED amounts');

      // 80 + 50 (the IDR one) + 50. The income is not an expense.
      expect(find.text('AED 180 spent'), findsOneWidget);
      expect(find.text('1 expense has no AED amount and is not counted'), findsOneWidget);
      expect(find.text('Food 72%'), findsOneWidget);
      expect(find.text('Travel 28%'), findsOneWidget);

      await tester.tap(find.text('Food 72%'));
      await tester.pumpAndSettle();
      expect(find.text('AED 130 spent'), findsOneWidget);
      expect(find.text('72% of AED 180 total'), findsOneWidget);

      await sumIn(tester, 'Sum: IDR amounts');
      expect(find.text('IDR 225,000 spent'), findsOneWidget);
      expect(find.text('3 expenses have no IDR amount and are not counted'), findsOneWidget);
      expect(find.text('Travel 100%'), findsOneWidget);

      await sumIn(tester, 'Sum: original currencies');
      expect(find.text('IDR 225,000 + AED 130 + USD 16 spent'), findsOneWidget);
    });
  });

  testWidgets('item categories are scaled into the picked currency', (tester) async {
    await show(tester, () async {
      await tester.tap(find.text('Items'));
      await tester.pumpAndSettle();
      await sumIn(tester, 'Sum: AED amounts');

      // Only the IDR transaction has items: its AED 50 splits 2:1.
      expect(find.text('AED 50 spent'), findsOneWidget);
      expect(find.text('Food 67%'), findsOneWidget);
      expect(find.text('Travel 33%'), findsOneWidget);
      expect(find.textContaining('not counted'), findsNothing);
    });
  });

  testWidgets('counts transactions beyond the first page', (tester) async {
    await show(
      tester,
      () async {
        expect(offsets, ['0', '1']);
        await sumIn(tester, 'Sum: AED amounts');
        expect(find.text('AED 110 spent'), findsOneWidget);
      },
      pages: [
        [_txn(1, 80, 'AED')],
        [_txn(2, 30, 'AED')],
      ],
    );
  });
}
