import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/models/receipt.dart';
import 'package:meowth/models/user.dart';
import 'package:meowth/screens/receipt_upload_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

ReceiptTransactionDraft _draft({int? paymentMethodId}) => ReceiptTransactionDraft(
      merchant: 'Cafe',
      amount: 12.5,
      currency: 'AED',
      type: 'expense',
      paymentMethodId: paymentMethodId,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  test('a draft reads the detected method, and is empty without one', () {
    expect(ReceiptTransactionDraft.fromJson({'payment_method_id': 3}).paymentMethodId, 3);
    expect(ReceiptTransactionDraft.fromJson({}).paymentMethodId, isNull);
  });

  // Opens the review screen on one draft, saves it, and returns what was sent.
  Future<Map<String, dynamic>> review(
    WidgetTester tester,
    ReceiptTransactionDraft draft,
    Future<void> Function() interact,
  ) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final created = <Map<String, dynamic>>[];
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: ReceiptUploadScreen(pendingReceiptId: 5, pendingDrafts: [draft]),
      ));
      await tester.pumpAndSettle();
      await interact();
      await tester.tap(find.text('Save All (1)'));
      await tester.pumpAndSettle();
    }, () => MockClient((req) async {
          if (req.url.path == '/payment-methods') {
            return http.Response(
                jsonEncode([
                  {'id': 3, 'name': 'Cash', 'type': 'cash'},
                  {'id': 4, 'name': 'Wallet', 'type': 'cash'},
                ]),
                200);
          }
          if (req.method == 'POST' && req.url.path == '/transactions') {
            created.add(jsonDecode(req.body) as Map<String, dynamic>);
            return http.Response('{"id":9}', 201);
          }
          if (req.method == 'PATCH') return http.Response('', 204);
          return http.Response('[]', 200);
        }));
    return created.single;
  }

  testWidgets('a detected method is preselected and saved', (tester) async {
    final sent = await review(tester, _draft(paymentMethodId: 3), () async {
      expect(find.text('Cash'), findsOneWidget);
    });
    expect(sent['payment_method_id'], 3);
  });

  testWidgets('nothing detected stays empty, even with a preferred method', (tester) async {
    await SessionManager.instance
        .login(const User(id: 1, name: 'Fahmi', preferredPaymentMethodId: 4));

    final sent = await review(tester, _draft(), () async {
      expect(find.text('No payment method'), findsOneWidget);
    });
    expect(sent.containsKey('payment_method_id'), isFalse);
  });

  testWidgets('a method can be picked by hand', (tester) async {
    final sent = await review(tester, _draft(), () async {
      await tester.tap(find.text('No payment method'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wallet').last);
      await tester.pumpAndSettle();
    });
    expect(sent['payment_method_id'], 4);
  });

  testWidgets('a method that no longer exists is left empty', (tester) async {
    final sent = await review(tester, _draft(paymentMethodId: 99), () async {
      expect(find.text('No payment method'), findsOneWidget);
    });
    expect(sent.containsKey('payment_method_id'), isFalse);
  });
}
