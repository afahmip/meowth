import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/transaction.dart';
import 'package:meowth/models/user.dart';
import 'package:meowth/screens/categories_screen.dart';
import 'package:meowth/screens/profile_screen.dart';
import 'package:meowth/screens/transaction_form_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _paymentMethodsJson = '['
    '{"id":1,"name":"Credit Card","emoji":"💳","type":"credit"},'
    '{"id":2,"name":"Cash","emoji":"💵","type":"cash"}'
    ']';

const _salsa = User(
  id: 2,
  name: 'Salsa',
  preferredCurrency: 'IDR',
  preferredPaymentMethodId: 2,
);

// Payment method names carry emoji, which http.Response would otherwise try
// to encode as Latin-1.
http.Response _json(String body, [int status = 200]) => http.Response(
      body,
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

// Stands in for the backend: payment methods and the preferences endpoint,
// which echoes back the user it was asked to store.
http.Client _fakeServer({List<Map<String, dynamic>>? savedPreferences}) =>
    MockClient((req) async {
      if (req.url.path == '/payment-methods') {
        return _json(_paymentMethodsJson);
      }
      if (req.url.path == '/users/me/preferences') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        savedPreferences?.add(body);
        return _json(jsonEncode({'id': 2, 'name': 'Salsa', ...body}));
      }
      return _json('[]');
    });

Transaction _transaction({int? paymentMethodId}) => Transaction.fromJson({
      'id': 1,
      'source': 'manual',
      'merchant': 'Cafe',
      'amount': 12.5,
      'currency': 'AED',
      'type': 'expense',
      'payment_method_id': paymentMethodId,
      'items': [],
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  group('session', () {
    test('keeps preferences across a restart', () async {
      await SessionManager.instance.login(_salsa);
      SessionManager.instance.currentUser.value = null;

      await SessionManager.instance.load();

      final user = SessionManager.instance.currentUser.value!;
      expect(user.preferredCurrency, 'IDR');
      expect(user.preferredPaymentMethodId, 2);
    });

    test('clearing a preference forgets it', () async {
      await SessionManager.instance.login(_salsa);
      await SessionManager.instance
          .updateUser(const User(id: 2, name: 'Salsa', preferredCurrency: 'IDR'));
      SessionManager.instance.currentUser.value = null;

      await SessionManager.instance.load();

      expect(SessionManager.instance.preferredPaymentMethodId, isNull);
      expect(SessionManager.instance.preferredCurrency, 'IDR');
    });

    test('falls back to AED when no currency is preferred', () async {
      await SessionManager.instance.login(const User(id: 1, name: 'Fahmi'));

      expect(SessionManager.instance.preferredCurrency, 'AED');
    });
  });

  group('profile', () {
    testWidgets('shows the saved preferences', (tester) async {
      await SessionManager.instance.login(_salsa);

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
        await tester.pumpAndSettle();

        expect(find.text('IDR'), findsOneWidget);
        expect(find.text('💵 Cash'), findsOneWidget);
      }, _fakeServer);
    });

    testWidgets('saves a changed currency and keeps the payment method', (tester) async {
      await SessionManager.instance.login(_salsa);
      final saved = <Map<String, dynamic>>[];

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.text('IDR'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD').last);
        await tester.pumpAndSettle();

        expect(saved, [
          {'preferred_currency': 'USD', 'preferred_payment_method_id': 2},
        ]);
        expect(SessionManager.instance.preferredCurrency, 'USD');
        expect(SessionManager.instance.preferredPaymentMethodId, 2);
      }, () => _fakeServer(savedPreferences: saved));
    });

    testWidgets('can clear the payment method', (tester) async {
      await SessionManager.instance.login(_salsa);
      final saved = <Map<String, dynamic>>[];

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.text('💵 Cash'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('None').last);
        await tester.pumpAndSettle();

        expect(saved, [
          {'preferred_currency': 'IDR', 'preferred_payment_method_id': null},
        ]);
        expect(SessionManager.instance.preferredPaymentMethodId, isNull);
      }, () => _fakeServer(savedPreferences: saved));
    });

    testWidgets('keeps the old value when saving fails', (tester) async {
      await SessionManager.instance.login(_salsa);

      await http.runWithClient(() async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: ProfileScreen())),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('IDR'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD').last);
        await tester.pumpAndSettle();

        expect(find.text('Could not save preferences'), findsOneWidget);
        expect(SessionManager.instance.preferredCurrency, 'IDR');
      }, () => MockClient((req) async {
            if (req.url.path == '/payment-methods') {
              return _json(_paymentMethodsJson);
            }
            return http.Response('boom', 500);
          }));
    });
  });

  group('profile settings', () {
    testWidgets('opens the categories list', (tester) async {
      await SessionManager.instance.login(_salsa);

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);

        await tester.tap(find.text('Categories'));
        await tester.pumpAndSettle();

        expect(find.byType(CategoriesScreen), findsOneWidget);
      }, _fakeServer);
    });

    testWidgets('a payment method deleted there leaves the preference dropdown', (tester) async {
      await SessionManager.instance.login(_salsa);
      final methods = [
        {'id': 2, 'name': 'Cash', 'emoji': '💵', 'type': 'cash'},
      ];

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: ProfileScreen()));
        await tester.pumpAndSettle();
        expect(find.text('💵 Cash'), findsOneWidget);

        await tester.tap(find.text('Payment Methods'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.delete_outline));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.text('💵 Cash'), findsNothing);
        expect(find.text('None'), findsOneWidget);
      }, () => MockClient((req) async {
            if (req.method == 'DELETE') {
              methods.clear();
              return http.Response('', 204);
            }
            if (req.url.path == '/payment-methods') return _json(jsonEncode(methods));
            return _json('[]');
          }));
    });
  });

  group('new transaction defaults', () {
    Future<void> pumpForm(WidgetTester tester, {Transaction? transaction}) {
      // Tall enough that the payment method field, far down the form, is on
      // screen rather than beyond the viewport.
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      return http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: TransactionFormScreen(
            api: const TransactionApi('http://x'),
            transaction: transaction,
          ),
        ));
        await tester.pumpAndSettle();
      }, _fakeServer);
    }

    testWidgets('start with the preferred currency and payment method', (tester) async {
      await SessionManager.instance.login(_salsa);

      await pumpForm(tester);

      expect(find.text('IDR'), findsOneWidget);
      expect(find.text('AED'), findsNothing);
      expect(find.text('💵 Cash'), findsOneWidget);
    });

    testWidgets('start with AED and no payment method when nothing is preferred', (tester) async {
      await SessionManager.instance.login(const User(id: 1, name: 'Fahmi'));

      await pumpForm(tester);

      expect(find.text('AED'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
    });

    testWidgets('do not override an existing transaction', (tester) async {
      await SessionManager.instance.login(_salsa);

      await pumpForm(tester, transaction: _transaction());

      expect(find.text('AED'), findsOneWidget);
      expect(find.text('IDR'), findsNothing);
      expect(find.text('None'), findsOneWidget);
      expect(find.text('💵 Cash'), findsNothing);
    });

    testWidgets('ignore a preferred payment method that no longer exists', (tester) async {
      await SessionManager.instance.login(const User(
        id: 2,
        name: 'Salsa',
        preferredCurrency: 'IDR',
        preferredPaymentMethodId: 99,
      ));

      await pumpForm(tester);

      expect(find.text('None'), findsOneWidget);
    });
  });
}
