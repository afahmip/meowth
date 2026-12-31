import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/models/budget_plan.dart';
import 'package:meowth/screens/budget_plan_form_screen.dart';
import 'package:meowth/screens/budget_plans_screen.dart';
import 'package:meowth/screens/home_screen.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:meowth/utils/number_format.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A tiny in-memory stand-in for the plans API (plus the categories the form
// and detail screens ask for), logging each request as "METHOD /path".
class _FakeServer {
  final List<Map<String, dynamic>> plans = [];
  final List<String> log = [];
  final List<Map<String, dynamic>> bodies = [];
  final categories = [
    {'id': 1, 'name': 'Food', 'emoji': '🍜'},
    {'id': 2, 'name': 'Transport', 'emoji': '🚆'},
  ];
  bool failing = false;
  int _nextId = 1;

  Map<String, dynamic> add({
    required String name,
    String currency = 'JPY',
    String notes = '',
    String by = 'Fahmi',
    List<Map<String, dynamic>> items = const [],
  }) {
    final plan = <String, dynamic>{
      'id': _nextId++,
      'name': name,
      'notes': notes,
      'currency': currency,
      'created_by_name': by,
      'created_at': '2026-12-01 10:00:00',
      'updated_at': '2026-12-01 10:00:00',
    };
    _setItems(plan, items);
    plans.add(plan);
    return plan;
  }

  void _setItems(Map<String, dynamic> plan, List<dynamic> items) {
    var itemId = 1;
    var total = 0.0;
    final stored = <Map<String, dynamic>>[];
    for (final raw in items) {
      final it = Map<String, dynamic>.from(raw as Map);
      final amount = (it['amount'] as num).toDouble();
      final quantity = (it['quantity'] as num?)?.toInt() ?? 1;
      total += amount * quantity;
      stored.add({
        'id': itemId++,
        'description': it['description'],
        'amount': amount,
        'quantity': quantity,
        'category_id': it['category_id'],
        'total': amount * quantity,
      });
    }
    plan['items'] = stored;
    plan['total'] = total;
    plan['item_count'] = stored.length;
  }

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  Future<http.Response> handle(http.Request req) async {
    final path = req.url.path;
    log.add('${req.method} $path');
    if (path == '/categories') return _json(categories);
    if (path == '/transactions') return _json({'items': [], 'has_more': false});
    if (!path.startsWith('/budget-plans')) return _json([]);
    if (failing) return http.Response('boom', 500);

    final idPart = path.length > '/budget-plans/'.length ? path.substring('/budget-plans/'.length) : null;
    final id = idPart == null ? null : int.tryParse(idPart);
    final index = id == null ? -1 : plans.indexWhere((p) => p['id'] == id);

    if (req.method == 'GET' && idPart == null) {
      return _json([
        for (final p in plans.reversed) Map<String, dynamic>.from(p)..remove('items'),
      ]);
    }
    if (req.method == 'GET') return index < 0 ? http.Response('not found', 404) : _json(plans[index]);

    if (req.method == 'POST') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      bodies.add(body);
      final plan = add(
        name: body['name'],
        currency: body['currency'],
        notes: body['notes'],
        items: (body['items'] as List).cast<Map<String, dynamic>>(),
      );
      return _json({'id': plan['id']}, 201);
    }
    if (req.method == 'PUT') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      bodies.add(body);
      if (index < 0) return http.Response('not found', 404);
      plans[index]
        ..['name'] = body['name']
        ..['notes'] = body['notes']
        ..['currency'] = body['currency'];
      _setItems(plans[index], body['items'] as List);
      return http.Response('', 204);
    }
    if (req.method == 'DELETE') {
      if (index < 0) return http.Response('not found', 404);
      plans.removeAt(index);
      return http.Response('', 204);
    }
    return http.Response('', 405);
  }
}

final _japanItems = [
  {'description': 'Flights', 'amount': 85000, 'quantity': 2, 'category_id': 2},
  {'description': 'Ramen', 'amount': 1200, 'quantity': 3, 'category_id': 99},
  {'description': 'Souvenirs', 'amount': 5000},
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  group('models', () {
    test('a plan from the list carries its count and total but no items', () {
      final plan = BudgetPlan.fromJson({
        'id': 3,
        'name': 'Trip to Japan',
        'notes': '',
        'currency': 'JPY',
        'total': 173600,
        'item_count': 2,
        'created_by_name': 'Fahmi',
        'created_at': 'a',
        'updated_at': 'b',
      });
      expect(plan.itemCount, 2);
      expect(plan.total, 173600);
      expect(plan.items, isEmpty);
      expect(plan.createdByName, 'Fahmi');
    });

    test('a full plan reads its items, and counts them when the count is missing', () {
      final plan = BudgetPlan.fromJson({
        'id': 3,
        'name': 'Trip',
        'currency': 'JPY',
        'items': [
          {'id': 1, 'description': 'Flights', 'amount': 85000, 'quantity': 2, 'category_id': 2, 'total': 170000},
          {'id': 2, 'description': 'Gum', 'amount': 3.5},
        ],
      });
      expect(plan.itemCount, 2);
      expect(plan.items.first.total, 170000);
      expect(plan.items.first.categoryId, 2);
      // An item without a stored total falls back to price × quantity.
      expect(plan.items.last.quantity, 1);
      expect(plan.items.last.total, 3.5);
    });

    test('the input is what the server expects', () {
      const input = BudgetPlanInput(
        name: 'Trip',
        notes: 'n',
        currency: 'JPY',
        items: [BudgetPlanItemInput(description: 'Flights', amount: 85000, quantity: 2, categoryId: 2)],
      );
      expect(input.toJson(), {
        'name': 'Trip',
        'notes': 'n',
        'currency': 'JPY',
        'items': [
          {'description': 'Flights', 'amount': 85000, 'quantity': 2, 'category_id': 2},
        ],
      });
    });

    test('formatMoney shows whole amounts plainly and fractions to the cent', () {
      expect(formatMoney('JPY', 173600), 'JPY 173,600');
      expect(formatMoney('AED', 12.5), 'AED 12.50');
      expect(formatMoney('USD', 0), 'USD 0');
    });
  });

  Future<void> bigView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> run(_FakeServer server, Future<void> Function() body) =>
      http.runWithClient(body, () => MockClient(server.handle));

  Future<void> showPlans(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: BudgetPlansScreen()));
    await tester.pumpAndSettle();
  }

  group('plan list', () {
    testWidgets('lists each plan with its total and who added it', (tester) async {
      await bigView(tester);
      final server = _FakeServer()
        ..add(name: 'Trip to Japan', items: _japanItems.cast<Map<String, dynamic>>())
        ..add(name: 'Groceries', currency: 'AED', by: 'Salsa', items: [
          {'description': 'Rice', 'amount': 25},
        ]);

      await run(server, () async {
        await showPlans(tester);

        expect(find.text('Trip to Japan'), findsOneWidget);
        expect(find.text('JPY 178,600'), findsOneWidget);
        expect(find.text('3 items · Fahmi'), findsOneWidget);
        expect(find.text('Groceries'), findsOneWidget);
        expect(find.text('AED 25'), findsOneWidget);
        expect(find.text('1 item · Salsa'), findsOneWidget);
      });
    });

    testWidgets('invites you to make a first plan', (tester) async {
      await bigView(tester);
      await run(_FakeServer(), () async {
        await showPlans(tester);
        expect(find.text('No budget plans yet'), findsOneWidget);
      });
    });

    testWidgets('reports a load failure and recovers on retry', (tester) async {
      await bigView(tester);
      final server = _FakeServer()
        ..add(name: 'Trip to Japan')
        ..failing = true;

      await run(server, () async {
        await showPlans(tester);
        expect(find.text('Could not load budget plans'), findsOneWidget);

        server.failing = false;
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(find.text('Trip to Japan'), findsOneWidget);
      });
    });
  });

  group('plan form', () {
    // Row n's fields, counting TextFields: 0 is the name and 1 the notes, then
    // each item row has a description, a quantity and a price.
    Finder field(int i) => find.byType(TextField).at(i);
    Finder desc(int row) => field(2 + 3 * row);
    Finder qty(int row) => field(3 + 3 * row);
    Finder price(int row) => field(4 + 3 * row);

    String total(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('plan-total'))).data!;

    testWidgets('creates a plan from the list, and it shows up there', (tester) async {
      await bigView(tester);
      final server = _FakeServer();

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.byTooltip('New plan'));
        await tester.pumpAndSettle();

        expect(find.text('New Plan'), findsOneWidget);
        await tester.enterText(field(0), 'Trip to Japan');
        await tester.enterText(field(1), 'Spring, two weeks');

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('JPY').last);
        await tester.pumpAndSettle();
        expect(total(tester), 'JPY 0');

        await tester.enterText(desc(0), 'Flights');
        await tester.enterText(qty(0), '2');
        await tester.enterText(price(0), '85000');
        await tester.pump();
        expect(total(tester), 'JPY 170,000');

        await tester.tap(find.text('Add Item'));
        await tester.pump();
        await tester.enterText(desc(1), 'Ramen');
        await tester.enterText(price(1), '1200.5');
        await tester.pump();
        expect(total(tester), 'JPY 171,200.50');

        // A row left blank is not saved.
        await tester.tap(find.text('Add Item'));
        await tester.pump();

        await tester.tap(find.text('Create Plan'));
        await tester.pumpAndSettle();

        final body = server.bodies.single;
        expect(body['name'], 'Trip to Japan');
        expect(body['notes'], 'Spring, two weeks');
        expect(body['currency'], 'JPY');
        expect(body['items'], [
          {'description': 'Flights', 'amount': 85000, 'quantity': 2, 'category_id': null},
          {'description': 'Ramen', 'amount': 1200.5, 'quantity': 1, 'category_id': null},
        ]);

        // Back on the list, with the new plan in it.
        expect(find.text('New Plan'), findsNothing);
        expect(find.text('Trip to Japan'), findsOneWidget);
        expect(find.text('JPY 171,200.50'), findsOneWidget);
      });
    });

    testWidgets('needs a name', (tester) async {
      await bigView(tester);
      final server = _FakeServer();

      await run(server, () async {
        await tester.pumpWidget(const MaterialApp(home: BudgetPlanFormScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Create Plan'));
        await tester.pumpAndSettle();

        expect(find.text('Give the plan a name'), findsOneWidget);
        expect(server.bodies, isEmpty);
      });
    });

    testWidgets('starts in the preferred currency with one empty row', (tester) async {
      await bigView(tester);
      await run(_FakeServer(), () async {
        await tester.pumpWidget(const MaterialApp(home: BudgetPlanFormScreen()));
        await tester.pumpAndSettle();

        expect(total(tester), 'AED 0');
        expect(find.text('Item, e.g. Flights'), findsOneWidget);
      });
    });

    testWidgets('removing a row takes its cost off the total', (tester) async {
      await bigView(tester);
      await run(_FakeServer(), () async {
        await tester.pumpWidget(const MaterialApp(home: BudgetPlanFormScreen()));
        await tester.pumpAndSettle();

        await tester.enterText(desc(0), 'Flights');
        await tester.enterText(price(0), '300');
        await tester.tap(find.text('Add Item'));
        await tester.pump();
        await tester.enterText(desc(1), 'Hotel');
        await tester.enterText(price(1), '200');
        await tester.pump();
        expect(total(tester), 'AED 500');

        await tester.tap(find.byTooltip('Remove item').first);
        await tester.pump();
        expect(total(tester), 'AED 200');
        expect(find.widgetWithText(TextField, 'Hotel'), findsOneWidget);
        expect(find.widgetWithText(TextField, 'Flights'), findsNothing);
      });
    });

    testWidgets('picks a category for an item', (tester) async {
      await bigView(tester);
      final server = _FakeServer();

      await run(server, () async {
        await tester.pumpWidget(const MaterialApp(home: BudgetPlanFormScreen()));
        await tester.pumpAndSettle();

        await tester.enterText(field(0), 'Trip');
        await tester.enterText(desc(0), 'Train pass');
        await tester.tap(find.text('Uncategorized'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('🚆 Transport').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create Plan'));
        await tester.pumpAndSettle();

        expect((server.bodies.single['items'] as List).single['category_id'], 2);
      });
    });
  });

  group('plan detail', () {
    testWidgets('shows the total and every item', (tester) async {
      await bigView(tester);
      final server = _FakeServer()
        ..add(
          name: 'Trip to Japan',
          notes: 'Two weeks in spring',
          items: _japanItems.cast<Map<String, dynamic>>(),
        );

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.text('Trip to Japan'));
        await tester.pumpAndSettle();

        expect(tester.widget<Text>(find.byKey(const Key('plan-detail-total'))).data, 'JPY 178,600');
        expect(find.text('3 items · Added by Fahmi'), findsOneWidget);
        expect(find.text('Two weeks in spring'), findsOneWidget);

        expect(find.text('Flights'), findsOneWidget);
        expect(find.text('2 × JPY 85,000 · 🚆 Transport'), findsOneWidget);
        expect(find.text('JPY 170,000'), findsOneWidget);
        // Unknown category: the line just leaves it out.
        expect(find.text('3 × JPY 1,200'), findsOneWidget);
        expect(find.text('JPY 3,600'), findsOneWidget);
        // Quantity 1 isn't spelled out.
        expect(find.text('Souvenirs'), findsOneWidget);
        expect(find.text('JPY 5,000'), findsOneWidget);
      });
    });

    testWidgets('editing saves the whole plan and refreshes the page', (tester) async {
      await bigView(tester);
      final server = _FakeServer()..add(name: 'Trip to Japan', items: _japanItems.cast<Map<String, dynamic>>());

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.text('Trip to Japan'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Edit'));
        await tester.pumpAndSettle();
        expect(find.text('Edit Plan'), findsOneWidget);
        expect(find.widgetWithText(TextField, 'Flights'), findsOneWidget);

        await tester.enterText(find.byType(TextField).at(0), 'Japan 2027');
        // Drop the first item (Flights).
        await tester.tap(find.byTooltip('Remove item').first);
        await tester.pump();
        await tester.tap(find.text('Save Changes'));
        await tester.pumpAndSettle();

        final body = server.bodies.single;
        expect(body['name'], 'Japan 2027');
        expect((body['items'] as List).map((i) => i['description']), ['Ramen', 'Souvenirs']);
        // Ramen's category (99) isn't in the category list, so it's let go.
        expect((body['items'] as List).map((i) => i['category_id']), [null, null]);
        expect(server.log, contains('PUT /budget-plans/1'));

        expect(find.text('Japan 2027'), findsOneWidget);
        expect(tester.widget<Text>(find.byKey(const Key('plan-detail-total'))).data, 'JPY 8,600');
      });
    });

    testWidgets('a category that still exists is kept on save', (tester) async {
      await bigView(tester);
      final server = _FakeServer()..add(name: 'Trip', items: _japanItems.cast<Map<String, dynamic>>());

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.text('Trip'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Edit'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Changes'));
        await tester.pumpAndSettle();

        expect((server.bodies.single['items'] as List).map((i) => i['category_id']), [2, null, null]);
      });
    });

    testWidgets('deleting asks first, then removes the plan from the list', (tester) async {
      await bigView(tester);
      final server = _FakeServer()
        ..add(name: 'Trip to Japan', items: _japanItems.cast<Map<String, dynamic>>())
        ..add(name: 'Groceries');

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.text('Trip to Japan'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Delete'));
        await tester.pumpAndSettle();
        expect(find.text('Delete plan?'), findsOneWidget);

        // Backing out of the dialog deletes nothing.
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);

        await tester.tap(find.byTooltip('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(server.log, contains('DELETE /budget-plans/1'));
        expect(find.text('Budget Plans'), findsOneWidget);
        expect(find.text('Trip to Japan'), findsNothing);
        expect(find.text('Groceries'), findsOneWidget);
      });
    });

    testWidgets('going back returns to the list', (tester) async {
      await bigView(tester);
      final server = _FakeServer()..add(name: 'Trip to Japan');

      await run(server, () async {
        await showPlans(tester);
        await tester.tap(find.text('Trip to Japan'));
        await tester.pumpAndSettle();
        expect(find.text('No items in this plan yet — tap edit to add some.'), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('Budget Plans'), findsOneWidget);
        expect(find.byTooltip('New plan'), findsOneWidget);
      });
    });
  });

  testWidgets('the home screen opens the budget plans', (tester) async {
    await bigView(tester);
    await run(_FakeServer(), () async {
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Budget Plans'));
      await tester.pumpAndSettle();

      expect(find.text('Budget Plans'), findsOneWidget);
      expect(find.text('No budget plans yet'), findsOneWidget);
    });
  });

  testWidgets('the home app bar leaves categories and payment methods to Profile', (tester) async {
    await bigView(tester);
    await run(_FakeServer(), () async {
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Categories'), findsNothing);
      expect(find.byTooltip('Payment Methods'), findsNothing);
      for (final tooltip in ['Budget Plans', 'Pending Receipts', 'Profile']) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: tooltip);
      }
    });
  });
}
