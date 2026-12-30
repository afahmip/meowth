import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/receipt.dart';
import 'package:meowth/models/transaction.dart';
import 'package:meowth/screens/pending_receipts_screen.dart';
import 'package:meowth/screens/receipt_upload_screen.dart';
import 'package:meowth/screens/transaction_detail_screen.dart';
import 'package:meowth/screens/transaction_form_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:meowth/widgets/other_amounts_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

Transaction _transaction({List<Map<String, dynamic>> otherAmounts = const []}) =>
    Transaction.fromJson({
      'id': 1,
      'source': 'manual',
      'merchant': 'Duty Free',
      'amount': 50,
      'currency': 'AED',
      'other_amounts': otherAmounts,
      'type': 'expense',
      'items': [],
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  group('models', () {
    test('a transaction reads its other amounts, and tolerates an old response without them', () {
      final t = _transaction(otherAmounts: [
        {'currency': 'usd', 'amount': 13.61},
      ]);
      expect(t.otherAmounts.single.currency, 'USD');
      expect(t.otherAmounts.single.amount, 13.61);

      final old = Transaction.fromJson({
        'id': 2,
        'source': 'manual',
        'amount': 1,
        'currency': 'AED',
        'type': 'expense',
      });
      expect(old.otherAmounts, isEmpty);
    });

    test('a scanned receipt draft reads the currencies the model found', () {
      final draft = ReceiptTransactionDraft.fromJson({
        'merchant': 'Airport Shop',
        'amount': 50,
        'currency': 'AED',
        'other_amounts': [
          {'currency': 'USD', 'amount': 13.61},
        ],
        'type': 'expense',
      });
      expect(draft.otherAmounts.single.currency, 'USD');

      final plain = ReceiptTransactionDraft.fromJson({
        'merchant': 'Cafe',
        'amount': 5,
        'currency': 'AED',
        'type': 'expense',
      });
      expect(plain.otherAmounts, isEmpty);
    });

    test('cleanOtherAmounts drops the main currency, repeats and empty amounts', () {
      final cleaned = cleanOtherAmounts(const [
        TransactionAmount(currency: 'aed', amount: 50),
        TransactionAmount(currency: 'usd', amount: 13.61),
        TransactionAmount(currency: 'USD', amount: 1),
        TransactionAmount(currency: 'IDR', amount: 0),
        TransactionAmount(currency: '', amount: 5),
        TransactionAmount(currency: 'THB', amount: 460),
      ], 'AED');

      expect(cleaned.map((a) => '${a.currency} ${a.amount}'), ['USD 13.61', 'THB 460.0']);
    });

    test('a saved transaction always sends other_amounts, so an edit can clear them', () {
      const none = TransactionInput(amount: 5, currency: 'AED', type: 'expense');
      expect(none.toJson()['other_amounts'], isEmpty);

      const some = TransactionInput(
        amount: 50,
        currency: 'AED',
        type: 'expense',
        otherAmounts: [TransactionAmount(currency: 'USD', amount: 13.61)],
      );
      expect(some.toJson()['other_amounts'], [
        {'currency': 'USD', 'amount': 13.61},
      ]);
    });
  });

  group('editor', () {
    Future<List<TransactionAmount>> pumpEditor(
      WidgetTester tester, {
      List<TransactionAmount> initial = const [],
      String primary = 'AED',
    }) async {
      final latest = <TransactionAmount>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OtherAmountsEditor(
              initial: initial,
              primaryCurrency: primary,
              onChanged: (amounts) => latest
                ..clear()
                ..addAll(amounts),
            ),
          ),
        ),
      ));
      return latest;
    }

    testWidgets('adds a row for the next free currency and reports its amount', (tester) async {
      final latest = await pumpEditor(tester);

      await tester.tap(find.text('Add another currency'));
      await tester.pumpAndSettle();
      // AED is the main currency, so the first free one is IDR.
      expect(find.text('IDR'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '210000');
      await tester.pump();

      expect(latest.single.currency, 'IDR');
      expect(latest.single.amount, 210000);
    });

    testWidgets('a row left empty is not reported', (tester) async {
      final latest = await pumpEditor(tester);

      await tester.tap(find.text('Add another currency'));
      await tester.pumpAndSettle();

      expect(latest, isEmpty);
    });

    testWidgets('removes a row', (tester) async {
      final latest = await pumpEditor(tester, initial: const [
        TransactionAmount(currency: 'USD', amount: 13.61),
      ]);
      expect(find.text('USD'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove currency'));
      await tester.pumpAndSettle();

      expect(find.text('USD'), findsNothing);
      expect(latest, isEmpty);
    });

    testWidgets('stops offering to add once every currency is used', (tester) async {
      await pumpEditor(tester, primary: 'AED', initial: const [
        TransactionAmount(currency: 'IDR', amount: 1),
        TransactionAmount(currency: 'SGD', amount: 1),
        TransactionAmount(currency: 'THB', amount: 1),
        TransactionAmount(currency: 'USD', amount: 1),
      ]);

      expect(find.text('Add another currency'), findsNothing);
    });
  });

  group('transaction form', () {
    Future<List<Map<String, dynamic>>> pumpEditForm(
      WidgetTester tester,
      Transaction transaction,
      Future<void> Function() interact,
    ) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final patches = <Map<String, dynamic>>[];
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: TransactionFormScreen(
            api: const TransactionApi('http://x'),
            transaction: transaction,
          ),
        ));
        await tester.pumpAndSettle();
        await interact();
      }, () => MockClient((req) async {
            if (req.method == 'PATCH' && req.url.path == '/transactions/1') {
              patches.add(jsonDecode(req.body) as Map<String, dynamic>);
              return http.Response('', 204);
            }
            return http.Response('[]', 200);
          }));
      return patches;
    }

    testWidgets('shows the existing amounts and saves a newly added one', (tester) async {
      final patches = await pumpEditForm(
        tester,
        _transaction(otherAmounts: [
          {'currency': 'USD', 'amount': 13.61},
        ]),
        () async {
          expect(find.text('13.61'), findsOneWidget);

          await tester.tap(find.text('Add another currency'));
          await tester.pumpAndSettle();
          await tester.enterText(find.widgetWithText(TextField, 'Amount').last, '210000');
          await tester.tap(find.text('Save Changes'));
          await tester.pumpAndSettle();
        },
      );

      expect(patches.single['other_amounts'], [
        {'currency': 'USD', 'amount': 13.61},
        {'currency': 'IDR', 'amount': 210000.0},
      ]);
    });

    testWidgets('removing them all clears them on the server', (tester) async {
      final patches = await pumpEditForm(
        tester,
        _transaction(otherAmounts: [
          {'currency': 'USD', 'amount': 13.61},
        ]),
        () async {
          await tester.tap(find.byTooltip('Remove currency'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Save Changes'));
          await tester.pumpAndSettle();
        },
      );

      expect(patches.single['other_amounts'], isEmpty);
    });

    testWidgets('changing the main currency to one already listed drops that row', (tester) async {
      final patches = await pumpEditForm(
        tester,
        _transaction(otherAmounts: [
          {'currency': 'IDR', 'amount': 210000},
        ]),
        () async {
          // Main currency AED -> IDR, which the other-amounts row also uses.
          await tester.tap(find.text('AED').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('IDR').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Save Changes'));
          await tester.pumpAndSettle();
        },
      );

      expect(patches.single['currency'], 'IDR');
      expect(patches.single['other_amounts'], isEmpty);
    });
  });

  group('new receipt review', () {
    testWidgets('pre-fills the currencies found and saves them', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final created = <Map<String, dynamic>>[];
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(
          home: ReceiptUploadScreen(
            pendingReceiptId: 5,
            pendingDrafts: [
              ReceiptTransactionDraft(
                merchant: 'Warung',
                amount: 225000,
                currency: 'IDR',
                otherAmounts: [TransactionAmount(currency: 'AED', amount: 50)],
                type: 'expense',
              ),
            ],
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextField, '50'), findsOneWidget);
        await tester.tap(find.text('Save All (1)'));
        await tester.pumpAndSettle();
      }, () => MockClient((req) async {
            if (req.method == 'POST' && req.url.path == '/transactions') {
              created.add(jsonDecode(req.body) as Map<String, dynamic>);
              return http.Response('{"id":9}', 201);
            }
            if (req.method == 'PATCH') return http.Response('', 204);
            return http.Response('[]', 200);
          }));

      expect(created.single['currency'], 'IDR');
      expect(created.single['other_amounts'], [
        {'currency': 'AED', 'amount': 50},
      ]);
    });
  });

  group('pending receipt cards', () {
    testWidgets('show other currencies, totalled only when every purchase has them', (tester) async {
      Map<String, dynamic> purchase(List<Map<String, dynamic>> others) => {
            'merchant': 'Warung',
            'amount': 100000,
            'currency': 'IDR',
            'other_amounts': others,
            'type': 'expense',
          };
      const aed = {'currency': 'AED', 'amount': 22.5};
      const usd = {'currency': 'USD', 'amount': 6};

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: PendingReceiptsScreen()));
        await tester.pumpAndSettle();
      }, () => MockClient((req) async => http.Response(
            jsonEncode([
              {
                'id': 1,
                'filename': 'a.jpg',
                'transaction_ids': [],
                'created_at': '2026-12-30 10:00:00',
                'transactions': [purchase([aed, usd]), purchase([aed])],
              },
            ]),
            200,
          )));

      expect(find.text('Also AED 45'), findsOneWidget);
    });
  });

  group('transaction detail', () {
    Future<void> pumpDetail(WidgetTester tester, Transaction transaction) {
      return http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: TransactionDetailScreen(
            transaction: transaction,
            api: const TransactionApi('http://x'),
          ),
        ));
        await tester.pumpAndSettle();
      }, () => MockClient((_) async => http.Response('[]', 200)));
    }

    testWidgets('lists each other currency', (tester) async {
      await pumpDetail(
        tester,
        _transaction(otherAmounts: [
          {'currency': 'USD', 'amount': 13.61},
          {'currency': 'IDR', 'amount': 210000},
        ]),
      );

      expect(find.text('Also in USD'), findsOneWidget);
      expect(find.text('13.61'), findsOneWidget);
      expect(find.text('Also in IDR'), findsOneWidget);
      expect(find.text('210,000'), findsOneWidget);
    });

    testWidgets('shows nothing extra for a single-currency transaction', (tester) async {
      await pumpDetail(tester, _transaction());

      expect(find.textContaining('Also in'), findsNothing);
    });
  });
}
