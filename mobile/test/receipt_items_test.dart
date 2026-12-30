import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/receipt.dart';
import 'package:meowth/models/transaction.dart';
import 'package:meowth/screens/transaction_form_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:meowth/widgets/receipt_items_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_file_selector.dart';

ReceiptTransactionDraft _draft({
  String merchant = 'Cafe',
  double amount = 42.5,
  String currency = 'AED',
  List<ReceiptItemDraft> items = const [ReceiptItemDraft(description: 'Latte', amount: 20)],
}) =>
    ReceiptTransactionDraft(
      merchant: merchant,
      amount: amount,
      currency: currency,
      type: 'expense',
      items: items,
    );

Map<String, dynamic> _draftJson({
  String merchant = 'Cafe',
  num amount = 12.5,
  String currency = 'AED',
  List<Map<String, dynamic>> items = const [
    {'description': 'Latte', 'amount': 8, 'quantity': 2},
    {'description': 'Cake', 'amount': 4.5, 'quantity': 1, 'category_id': 3},
  ],
}) =>
    {
      'merchant': merchant,
      'amount': amount,
      'currency': currency,
      'type': 'expense',
      'transaction_date': '2026-12-01',
      'items': items,
    };

void main() {
  group('bestReceiptMatch', () {
    test('picks the purchase closest in amount', () {
      final candidates = [_draft(amount: 99), _draft(amount: 12), _draft(amount: 40)];
      expect(bestReceiptMatch(candidates, amount: 12.5, currency: 'AED'), 1);
    });

    test('prefers the same currency over a closer amount in another one', () {
      final candidates = [_draft(amount: 12.5, currency: 'USD'), _draft(amount: 80, currency: 'AED')];
      expect(bestReceiptMatch(candidates, amount: 12.5, currency: 'aed'), 1);
    });

    test('prefers a purchase that has items over one that does not', () {
      final candidates = [_draft(amount: 12.5, items: const []), _draft(amount: 90)];
      expect(bestReceiptMatch(candidates, amount: 12.5, currency: 'AED'), 1);
    });

    test('is -1 when there is nothing to pick from', () {
      expect(bestReceiptMatch(const [], amount: 1, currency: 'AED'), -1);
    });
  });

  test('receiptTotalDiffers only compares like with like', () {
    expect(receiptTotalDiffers(_draft(amount: 42.5), amount: 42.5, currency: 'AED'), isFalse);
    expect(receiptTotalDiffers(_draft(amount: 42.5), amount: 40, currency: 'AED'), isTrue);
    // Different currencies can't be compared, so there's nothing to flag.
    expect(receiptTotalDiffers(_draft(amount: 42.5, currency: 'USD'), amount: 40, currency: 'AED'), isFalse);
  });

  group('receiptOtherAmounts', () {
    ReceiptTransactionDraft paid(double amount, String currency, Map<String, double> others) =>
        ReceiptTransactionDraft(
          merchant: 'Cafe',
          amount: amount,
          currency: currency,
          type: 'expense',
          otherAmounts: [
            for (final e in others.entries) TransactionAmount(currency: e.key, amount: e.value),
          ],
        );
    List<String> found(List<ReceiptTransactionDraft> purchases) => [
          for (final a in receiptOtherAmounts(purchases, amount: 12.5, currency: 'AED'))
            '${a.currency} ${a.amount}',
        ];

    test('includes the paid currency when the transaction is saved in another', () {
      expect(found([paid(55000, 'IDR', {'AED': 12.5})]), ['IDR 55000.0']);
    });

    test('picks the matching purchase out of several', () {
      expect(found([paid(99, 'AED', {'USD': 27}), paid(12.5, 'AED', {'IDR': 55000})]), ['IDR 55000.0']);
    });

    test('does not guess between several purchases', () {
      expect(found([paid(99, 'AED', {'USD': 27}), paid(80, 'AED', {'IDR': 55000})]), isEmpty);
    });
  });

  group('ReceiptAnalysis', () {
    test('reads what the server found', () {
      final a = ReceiptAnalysis.fromJson({
        'id': 7,
        'transactions': [_draftJson()],
      });
      expect(a.receiptId, 7);
      expect(a.error, isNull);
      expect(a.transactions.single.items.map((i) => i.description), ['Latte', 'Cake']);
      expect(a.transactions.single.items.last.categoryId, 3);
    });

    test('reads a failed analysis, and a plain attach with no analysis at all', () {
      final failed = ReceiptAnalysis.fromJson({
        'id': 8,
        'transactions': [],
        'analysis_error': 'Claude API rate limit exceeded',
      });
      expect(failed.error, 'Claude API rate limit exceeded');
      expect(failed.transactions, isEmpty);

      final plain = ReceiptAnalysis.fromJson({'id': 9});
      expect(plain.transactions, isEmpty);
      expect(plain.error, isNull);
    });
  });

  group('transaction form', () {
    late FakeFileSelector picker;
    late Directory tmp;
    late String pdfPath;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SessionManager.instance.currentUser.value = null;
      picker = FakeFileSelector();
      FileSelectorPlatform.instance = picker;
      tmp = Directory.systemTemp.createTempSync('receipt_items_test');
      pdfPath = (File('${tmp.path}/receipt.pdf')..writeAsStringSync('%PDF-1.4 body')).path;
      picker.paths = [pdfPath];
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    // What the fake server saw, in order, as "METHOD /path" with the decoded
    // JSON body where there is one.
    Future<List<String>> pumpForm(
      WidgetTester tester, {
      required Map<String, dynamic> uploadResponse,
      int uploadStatus = 201,
      bool existingItems = true,
      Future<void> Function(List<http.Request> uploads)? interact,
    }) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final seen = <String>[];
      final uploads = <http.Request>[];
      final transaction = Transaction.fromJson({
        'id': 1,
        'source': 'manual',
        'merchant': 'Cafe',
        'amount': 12.5,
        'currency': 'AED',
        'type': 'expense',
        'items': existingItems
            ? [
                {'id': 11, 'description': 'Old item', 'amount': 5, 'quantity': 1, 'created_at': ''},
              ]
            : [],
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: TransactionFormScreen(
            api: const TransactionApi('http://x'),
            transaction: transaction,
          ),
        ));
        await tester.pumpAndSettle();
        await interact?.call(uploads);
      }, () => MockClient((req) async {
            if (req.method == 'POST' && req.url.path == '/transactions/1/receipt') {
              uploads.add(req);
              return http.Response.bytes(utf8.encode(jsonEncode(uploadResponse)), uploadStatus,
                  headers: {'content-type': 'application/json; charset=utf-8'});
            }
            seen.add('${req.method} ${req.url.path}${req.body.isEmpty ? '' : ' ${req.body}'}');
            if (req.method == 'GET') return http.Response('[]', 200);
            return http.Response(req.method == 'POST' ? '{"ids":[]}' : '', req.method == 'POST' ? 201 : 204);
          }));
      return seen;
    }

    // Attaching reads the picked file from disk into the request, real IO
    // that never completes on the test's fake clock. So the tap (and with it
    // everything the handler goes on to await) runs on the real one, and the
    // widgets are pumped once the upload has had time to finish.
    Future<void> attachPdf(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.text('Attach PDF'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
    }

    // What the form does with the sheet's answer continues on the real clock
    // too (the sheet was opened from there), so tap on it and give that a
    // moment before pumping.
    Future<void> tapInSheet(WidgetTester tester, String label) async {
      await tester.runAsync(() async {
        await tester.tap(find.text(label));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
    }

    testWidgets('reads the receipt, and replacing swaps the items on save', (tester) async {
      final seen = await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [_draftJson()],
        },
        interact: (uploads) async {
          await attachPdf(tester);

          expect(uploads.single.body, contains('name="analyze"'));
          expect(uploads.single.body, contains('true'));
          expect(find.text('Items found on the receipt'), findsOneWidget);
          expect(find.text('Latte'), findsOneWidget);
          expect(find.text('Cake'), findsOneWidget);
          // Same total as the transaction, so no warning.
          expect(find.textContaining('the totals differ'), findsNothing);

          await tapInSheet(tester, 'Use these items');

          expect(find.text('Items updated from the receipt — save to keep the changes.'), findsOneWidget);
          expect(find.text('Old item'), findsNothing);
          expect(find.widgetWithText(TextField, 'Latte'), findsOneWidget);
          expect(find.widgetWithText(TextField, 'Cake'), findsOneWidget);

          await save(tester);
        },
      );

      // Nothing was written for the items until Save.
      expect(seen.where((s) => s.contains('Latte')).length, 1);
      expect(seen, contains('DELETE /transactions/1/items/11'));
      final added = seen.firstWhere((s) => s.startsWith('POST /transactions/1/items'));
      final addedItems = jsonDecode(added.substring('POST /transactions/1/items '.length)) as List;
      expect(addedItems.map((i) => i['description']), ['Latte', 'Cake']);
      expect(addedItems.map((i) => i['quantity']), [2, 1]);
      expect(addedItems.last['category_id'], 3);
    });

    testWidgets('adding keeps the items already on the transaction', (tester) async {
      final seen = await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [_draftJson()],
        },
        interact: (_) async {
          await attachPdf(tester);
          await tester.tap(find.text('Add to current items'));
          await tester.pumpAndSettle();
          await tapInSheet(tester, 'Use these items');

          expect(find.widgetWithText(TextField, 'Old item'), findsOneWidget);
          expect(find.widgetWithText(TextField, 'Latte'), findsOneWidget);
          await save(tester);
        },
      );

      expect(seen.any((s) => s.startsWith('DELETE')), isFalse);
      expect(seen.any((s) => s.startsWith('PATCH /transactions/1/items/11')), isTrue);
      final added = seen.firstWhere((s) => s.startsWith('POST /transactions/1/items'));
      final addedItems = jsonDecode(added.substring('POST /transactions/1/items '.length)) as List;
      expect(addedItems.map((i) => i['description']), ['Latte', 'Cake']);
    });

    testWidgets('only offers replace / add when there are items to replace', (tester) async {
      await pumpForm(
        tester,
        existingItems: false,
        uploadResponse: {
          'id': 5,
          'transactions': [_draftJson()],
        },
        interact: (_) async {
          await attachPdf(tester);

          expect(find.text('Items found on the receipt'), findsOneWidget);
          expect(find.text('Replace current items'), findsNothing);
          expect(find.text('Add to current items'), findsNothing);

          await tapInSheet(tester, 'Use these items');
          expect(find.widgetWithText(TextField, 'Latte'), findsOneWidget);
        },
      );
    });

    testWidgets('keeping my items leaves the form alone', (tester) async {
      final seen = await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [_draftJson()],
        },
        interact: (_) async {
          await attachPdf(tester);
          await tapInSheet(tester, 'Keep my items');

          expect(find.widgetWithText(TextField, 'Old item'), findsOneWidget);
          expect(find.widgetWithText(TextField, 'Latte'), findsNothing);
          await save(tester);
        },
      );

      // Only the existing item is written back; nothing is deleted or added.
      expect(seen.any((s) => s.startsWith('DELETE')), isFalse);
      expect(seen.any((s) => s.startsWith('POST /transactions/1/items')), isFalse);
      expect(seen.any((s) => s.startsWith('PATCH /transactions/1/items/11')), isTrue);
      expect(seen.any((s) => s.contains('Latte')), isFalse);
    });

    testWidgets('turning the switch off just attaches the receipt', (tester) async {
      await pumpForm(
        tester,
        uploadResponse: {'id': 5, 'transactions': [_draftJson()]},
        interact: (uploads) async {
          await tester.tap(find.byType(Switch));
          await tester.pumpAndSettle();
          await attachPdf(tester);

          expect(uploads.single.body, contains('false'));
          expect(find.text('Items found on the receipt'), findsNothing);
          expect(find.widgetWithText(TextField, 'Old item'), findsOneWidget);
        },
      );
    });

    testWidgets('says so when the receipt could not be read', (tester) async {
      await pumpForm(
        tester,
        uploadResponse: {'id': 5, 'transactions': [], 'analysis_error': 'Claude API rate limit exceeded'},
        interact: (_) async {
          await attachPdf(tester);

          expect(find.textContaining("Receipt attached, but its items couldn't be read"), findsOneWidget);
          expect(find.textContaining('rate limit exceeded'), findsOneWidget);
          expect(find.text('Items found on the receipt'), findsNothing);
          expect(find.widgetWithText(TextField, 'Old item'), findsOneWidget);
        },
      );
    });

    testWidgets('says so when the receipt has no line items', (tester) async {
      await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [_draftJson(items: const [])],
        },
        interact: (_) async {
          await attachPdf(tester);

          expect(find.text('Receipt attached. No line items were found on it.'), findsOneWidget);
          expect(find.text('Items found on the receipt'), findsNothing);
        },
      );
    });

    testWidgets('offers the other currencies, and saves them when accepted', (tester) async {
      final seen = await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [
            {
              ..._draftJson(items: const []),
              'other_amounts': [
                {'currency': 'IDR', 'amount': 55000},
              ],
            },
          ],
        },
        interact: (_) async {
          await attachPdf(tester);

          expect(find.text('Other currencies on the receipt'), findsOneWidget);
          await tapInSheet(tester, 'Add amounts');

          expect(find.text('Currency amounts added — save to keep the changes.'), findsOneWidget);
          expect(find.widgetWithText(TextField, '55,000'), findsOneWidget);
          await save(tester);
        },
      );

      final update = seen.firstWhere((s) => s.startsWith('PATCH /transactions/1 '));
      final body = jsonDecode(update.substring('PATCH /transactions/1 '.length));
      expect(body['other_amounts'], [
        {'currency': 'IDR', 'amount': 55000},
      ]);
    });

    testWidgets('a failed upload reports the error and changes nothing', (tester) async {
      await pumpForm(
        tester,
        uploadStatus: 502,
        uploadResponse: {},
        interact: (_) async {
          await attachPdf(tester);

          expect(find.text('Items found on the receipt'), findsNothing);
          expect(find.widgetWithText(TextField, 'Old item'), findsOneWidget);
          expect(find.byType(SnackBar), findsOneWidget);
        },
      );
    });

    testWidgets('a receipt with several purchases starts on the closest match', (tester) async {
      await pumpForm(
        tester,
        uploadResponse: {
          'id': 5,
          'transactions': [
            _draftJson(merchant: 'Far Shop', amount: 99, items: const [
              {'description': 'Sofa', 'amount': 99, 'quantity': 1},
            ]),
            _draftJson(merchant: 'Near Cafe', amount: 12.5, items: const [
              {'description': 'Espresso', 'amount': 12.5, 'quantity': 1},
            ]),
          ],
        },
        interact: (_) async {
          await attachPdf(tester);

          expect(find.textContaining('lists 2 purchases'), findsOneWidget);
          expect(find.text('Espresso'), findsOneWidget);
          expect(find.text('Sofa'), findsNothing);

          // Picking the other purchase swaps the items shown, and flags that
          // its total isn't this transaction's.
          await tester.tap(find.text('Far Shop'));
          await tester.pumpAndSettle();
          expect(find.text('Sofa'), findsOneWidget);
          expect(find.text('Espresso'), findsNothing);
          expect(find.textContaining('the totals differ'), findsOneWidget);

          await tapInSheet(tester, 'Use these items');
          expect(find.widgetWithText(TextField, 'Sofa'), findsOneWidget);
        },
      );
    });
  });
}
