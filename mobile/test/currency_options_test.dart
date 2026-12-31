import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/receipt.dart';
import 'package:meowth/models/user.dart';
import 'package:meowth/screens/budget_plan_form_screen.dart';
import 'package:meowth/screens/profile_screen.dart';
import 'package:meowth/screens/receipt_upload_screen.dart';
import 'package:meowth/screens/transaction_form_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:meowth/utils/currencies.dart';
import 'package:meowth/widgets/other_amounts_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Every place a currency is picked offers the same list.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  final sent = <Map<String, dynamic>>[];
  setUp(sent.clear);

  http.Client server() => MockClient((req) async {
        if (req.method != 'GET') {
          final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
          sent.add(body);
          if (req.url.path == '/users/me/preferences') {
            return http.Response(jsonEncode({'id': 1, 'name': 'Fahmi', ...body}), 200);
          }
          return http.Response('{"id":9}', req.method == 'POST' ? 201 : 204);
        }
        return http.Response('[]', 200);
      });

  Future<void> show(WidgetTester tester, Widget screen, Future<void> Function() body) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();
      await body();
    }, server);
  }

  // The options of each currency dropdown on screen.
  List<List<String?>> currencyLists(WidgetTester tester) => [
        for (final d in tester.widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>)))
          if (d.items!.any((i) => i.value == 'AED')) [for (final i in d.items!) i.value],
      ];

  Future<void> pick(WidgetTester tester, String from, String to) async {
    await tester.tap(find.text(from).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(to).last);
    await tester.pumpAndSettle();
  }

  test('the list is exactly the currencies in use for now', () {
    expect(supportedCurrencies, ['AED', 'IDR', 'SGD', 'JPY', 'MYR', 'USD']);
  });

  testWidgets('a new transaction: main and other currencies', (tester) async {
    await show(tester, const TransactionFormScreen(api: TransactionApi('http://x')), () async {
      expect(currencyLists(tester), [supportedCurrencies]);

      await pick(tester, 'AED', 'JPY');
      await tester.tap(find.text('Add another currency'));
      await tester.pumpAndSettle();

      // The second picker offers everything but the main currency.
      final other = find.descendant(
        of: find.byType(OtherAmountsEditor),
        matching: find.byType(DropdownButton<String>),
      );
      expect(
        tester.widget<DropdownButton<String>>(other).items!.map((i) => i.value),
        supportedCurrencies.where((c) => c != 'JPY'),
      );
    });
  });

  testWidgets('a preferred JPY can be chosen in the profile', (tester) async {
    await SessionManager.instance.login(const User(id: 1, name: 'Fahmi'));

    await show(tester, const ProfileScreen(), () async {
      expect(currencyLists(tester), [supportedCurrencies]);
      await pick(tester, 'AED', 'JPY');

      expect(sent.single['preferred_currency'], 'JPY');
      expect(SessionManager.instance.preferredCurrency, 'JPY');
    });
  });

  testWidgets('a scanned JPY receipt stays JPY', (tester) async {
    const screen = ReceiptUploadScreen(
      pendingReceiptId: 5,
      pendingDrafts: [ReceiptTransactionDraft(merchant: 'Lawson', amount: 850, currency: 'JPY', type: 'expense')],
    );

    await show(tester, screen, () async {
      expect(currencyLists(tester).first, supportedCurrencies);
      await tester.tap(find.text('Save All (1)'));
      await tester.pumpAndSettle();

      expect(sent.first['currency'], 'JPY');
    });
  });

  testWidgets('a receipt in an unlisted currency is not relabelled', (tester) async {
    const screen = ReceiptUploadScreen(
      pendingReceiptId: 5,
      pendingDrafts: [ReceiptTransactionDraft(merchant: '7-Eleven', amount: 460, currency: 'THB', type: 'expense')],
    );

    await show(tester, screen, () async {
      expect(currencyLists(tester).first, [...supportedCurrencies, 'THB']);
      await tester.tap(find.text('Save All (1)'));
      await tester.pumpAndSettle();

      expect(sent.first['currency'], 'THB');
    });
  });

  testWidgets('a budget plan', (tester) async {
    await show(tester, const BudgetPlanFormScreen(), () async {
      expect(currencyLists(tester), [supportedCurrencies]);
    });
  });
}
