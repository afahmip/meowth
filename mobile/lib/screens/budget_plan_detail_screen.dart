import 'package:flutter/material.dart';
import '../api/budget_plan_api.dart';
import '../api/category_api.dart';
import '../config.dart';
import '../models/budget_plan.dart';
import '../models/category.dart';
import '../utils/number_format.dart';
import 'budget_plan_form_screen.dart';

// A saved plan laid out for reading: the total, then each item with what it
// costs. Edit and delete live in the app bar. Pops with true when the plan
// was changed or deleted, so the list behind can refresh.
class BudgetPlanDetailScreen extends StatefulWidget {
  final int planId;

  // Shown in the app bar while the full plan is still loading.
  final String? title;

  const BudgetPlanDetailScreen({super.key, required this.planId, this.title});

  @override
  State<BudgetPlanDetailScreen> createState() => _BudgetPlanDetailScreenState();
}

class _BudgetPlanDetailScreenState extends State<BudgetPlanDetailScreen> {
  late final BudgetPlanApi _api;
  BudgetPlan? _plan;
  Map<int, Category> _categoriesById = {};
  String? _error;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _api = BudgetPlanApi(AppConfig.baseUrl);
    _load();
    // Only for labelling items — a plan reads fine without them.
    CategoryApi(AppConfig.baseUrl).list().then((cats) {
      if (mounted) setState(() => _categoriesById = {for (final c in cats) c.id: c});
    }).catchError((_) {});
  }

  // Keeps showing the plan it already has while a refresh is in flight.
  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final plan = await _api.get(widget.planId);
      if (mounted) setState(() => _plan = plan);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _edit() async {
    final plan = _plan;
    if (plan == null) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => BudgetPlanFormScreen(plan: plan)),
    );
    if (saved == true) {
      _changed = true;
      await _load();
    }
  }

  Future<void> _delete() async {
    final plan = _plan;
    if (plan == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete plan?'),
        content: Text('"${plan.name}" and its ${plan.itemCount} items will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _api.delete(plan.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF9FAFB),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: Text(
            plan?.name ?? widget.title ?? 'Plan',
            style: const TextStyle(color: Color(0xFF111827), fontSize: 17, fontWeight: FontWeight.w600),
          ),
          iconTheme: const IconThemeData(color: Color(0xFF111827)),
          actions: [
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit',
              onPressed: plan == null ? null : _edit,
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete',
              onPressed: plan == null ? null : _delete,
            ),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    final plan = _plan;
    if (plan == null) {
      if (_error != null) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.wifi_off_outlined, size: 48, color: Color(0xFF9CA3AF)),
              const SizedBox(height: 12),
              const Text('Could not load this plan',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Color(0xFF374151))),
              const SizedBox(height: 4),
              Text(_error!, style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
              const SizedBox(height: 16),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _header(plan),
          if (plan.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: Text(plan.notes, style: const TextStyle(fontSize: 14, color: Color(0xFF374151))),
            ),
          ],
          const SizedBox(height: 20),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('Items',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFF374151))),
          ),
          const SizedBox(height: 8),
          if (plan.items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'No items in this plan yet — tap edit to add some.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  for (var i = 0; i < plan.items.length; i++) ...[
                    if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                    _itemRow(plan, plan.items[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(BudgetPlan plan) {
    final byline = [
      '${plan.itemCount} ${plan.itemCount == 1 ? 'item' : 'items'}',
      if (plan.createdByName != null) 'Added by ${plan.createdByName}',
    ].join(' · ');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          const Text('Total budget', style: TextStyle(fontSize: 13, color: Color(0xFF6B7280))),
          const SizedBox(height: 4),
          Text(
            formatMoney(plan.currency, plan.total),
            key: const Key('plan-detail-total'),
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: Color(0xFF111827)),
          ),
          const SizedBox(height: 4),
          Text(byline, style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
        ],
      ),
    );
  }

  Widget _itemRow(BudgetPlan plan, BudgetPlanItem item) {
    final category = item.categoryId == null ? null : _categoriesById[item.categoryId];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.description,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Color(0xFF111827))),
                const SizedBox(height: 2),
                Text(
                  [
                    if (item.quantity > 1) '${item.quantity} × ${formatMoney(plan.currency, item.amount)}',
                    if (category != null) category.label,
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatMoney(plan.currency, item.total),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Color(0xFF111827)),
          ),
        ],
      ),
    );
  }
}
