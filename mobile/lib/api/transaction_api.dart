import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/summary.dart';
import '../models/transaction.dart';

class TransactionApi {
  final String baseUrl;

  const TransactionApi(this.baseUrl);

  Future<TransactionPage> list({
    String? categoryId,
    String? type,
    String? from,
    String? to,
    String? keyword,
    int limit = 100,
    int offset = 0,
  }) async {
    final params = <String, String>{
      if (categoryId != null) 'category_id': categoryId,
      if (type != null) 'type': type,
      if (from != null) 'from': from,
      if (to != null) 'to': to,
      if (keyword != null && keyword.isNotEmpty) 'q': keyword,
      'limit': '$limit',
      'offset': '$offset',
    };
    final uri = Uri.parse('$baseUrl/transactions').replace(queryParameters: params);
    final res = await http.get(uri);
    if (res.statusCode != 200) throw Exception('Failed to load transactions');
    return TransactionPage.fromJson(jsonDecode(res.body));
  }

  Future<TransactionSummary> summary({String? from, String? to, String? mode}) async {
    final params = <String, String>{
      if (from != null) 'from': from,
      if (to != null) 'to': to,
      if (mode != null) 'mode': mode,
    };
    final uri = Uri.parse('$baseUrl/transactions/summary')
        .replace(queryParameters: params.isEmpty ? null : params);
    final res = await http.get(uri);
    if (res.statusCode != 200) throw Exception('Failed to load summary');
    return TransactionSummary.fromJson(jsonDecode(res.body));
  }

  Future<int> create(TransactionInput input) async {
    final res = await http.post(
      Uri.parse('$baseUrl/transactions'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(input.toJson()),
    );
    if (res.statusCode != 201) throw Exception('Failed to create transaction');
    return jsonDecode(res.body)['id'];
  }

  Future<void> update(int id, TransactionInput input) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/transactions/$id'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(input.toJson()),
    );
    if (res.statusCode != 204) throw Exception('Failed to update transaction');
  }

  Future<void> delete(int id) async {
    final res = await http.delete(Uri.parse('$baseUrl/transactions/$id'));
    if (res.statusCode != 204) throw Exception('Failed to delete transaction');
  }

  Future<void> addItems(int transactionId, List<TransactionItemInput> items) async {
    if (items.isEmpty) return;
    final res = await http.post(
      Uri.parse('$baseUrl/transactions/$transactionId/items'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(items.map((i) => i.toJson()).toList()),
    );
    if (res.statusCode != 201) throw Exception('Failed to add items');
  }

  Future<void> updateItem(int transactionId, int itemId, TransactionItemInput item) async {
    final res = await http.patch(
      Uri.parse('$baseUrl/transactions/$transactionId/items/$itemId'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(item.toJson()),
    );
    if (res.statusCode != 204) throw Exception('Failed to update item');
  }

  Future<void> deleteItem(int transactionId, int itemId) async {
    final res =
        await http.delete(Uri.parse('$baseUrl/transactions/$transactionId/items/$itemId'));
    if (res.statusCode != 204) throw Exception('Failed to delete item');
  }
}
