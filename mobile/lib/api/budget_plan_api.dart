import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/budget_plan.dart';

class BudgetPlanApi {
  final String baseUrl;

  const BudgetPlanApi(this.baseUrl);

  Exception _failure(http.Response res, String fallback) =>
      Exception(res.body.isNotEmpty ? res.body.trim() : fallback);

  // Every plan, most recently changed first. Items are left out — only
  // their count and total — so fetch a plan with [get] to see them.
  Future<List<BudgetPlan>> list() async {
    final res = await http.get(Uri.parse('$baseUrl/budget-plans'));
    if (res.statusCode != 200) throw _failure(res, 'Failed to load budget plans');
    final List data = jsonDecode(res.body);
    return data.map((e) => BudgetPlan.fromJson(e)).toList();
  }

  Future<BudgetPlan> get(int id) async {
    final res = await http.get(Uri.parse('$baseUrl/budget-plans/$id'));
    if (res.statusCode != 200) throw _failure(res, 'Failed to load the budget plan');
    return BudgetPlan.fromJson(jsonDecode(res.body));
  }

  Future<int> create(BudgetPlanInput input) async {
    final res = await http.post(
      Uri.parse('$baseUrl/budget-plans'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(input.toJson()),
    );
    if (res.statusCode != 201) throw _failure(res, 'Failed to create the budget plan');
    return jsonDecode(res.body)['id'];
  }

  Future<void> update(int id, BudgetPlanInput input) async {
    final res = await http.put(
      Uri.parse('$baseUrl/budget-plans/$id'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(input.toJson()),
    );
    if (res.statusCode != 204) throw _failure(res, 'Failed to save the budget plan');
  }

  Future<void> delete(int id) async {
    final res = await http.delete(Uri.parse('$baseUrl/budget-plans/$id'));
    if (res.statusCode != 204) throw _failure(res, 'Failed to delete the budget plan');
  }
}
