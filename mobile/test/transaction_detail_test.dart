import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/transaction.dart';
import 'package:meowth/screens/transaction_detail_screen.dart';

Future<void> _pumpDetail(WidgetTester tester, Transaction transaction) {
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

Transaction _transaction({String? createdByName}) => Transaction.fromJson({
      'id': 1,
      'source': 'manual',
      'merchant': 'Cafe',
      'amount': 12.5,
      'currency': 'AED',
      'type': 'expense',
      'created_by': createdByName == null ? null : 2,
      'created_by_name': createdByName,
      'items': [],
    });

void main() {
  testWidgets('shows who added the transaction', (tester) async {
    await _pumpDetail(tester, _transaction(createdByName: 'Salsa'));

    expect(find.text('Added by'), findsOneWidget);
    expect(find.text('Salsa'), findsOneWidget);
  });

  testWidgets('hides the row when the creator is unknown', (tester) async {
    await _pumpDetail(tester, _transaction());

    expect(find.text('Added by'), findsNothing);
  });
}
