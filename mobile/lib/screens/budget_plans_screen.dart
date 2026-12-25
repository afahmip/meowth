import 'package:flutter/material.dart';
import '../api/budget_plan_api.dart';
import '../config.dart';
import '../models/budget_plan.dart';
import '../utils/number_format.dart';
import '../widgets/shimmer_placeholder.dart';
import 'budget_plan_detail_screen.dart';
import 'budget_plan_form_screen.dart';

// Every saved budget plan (e.g. "Trip to Japan"), most recently changed
// first, each with its total. Tap one to read it, or add a new one.
class BudgetPlansScreen extends StatefulWidget {
  const BudgetPlansScreen({super.key});

  @override
  State<BudgetPlansScreen> createState() => _BudgetPlansScreenState();
}

class _BudgetPlansScreenState extends State<BudgetPlansScreen> {
  late final BudgetPlanApi _api;
  List<BudgetPlan> _plans = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = BudgetPlanApi(AppConfig.baseUrl);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final plans = await _api.list();
      if (mounted) setState(() => _plans = plans);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const BudgetPlanFormScreen()),
    );
    if (saved == true) _load();
  }

  Future<void> _open(BudgetPlan plan) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => BudgetPlanDetailScreen(planId: plan.id, title: plan.name)),
    );
    // Cheap enough to always refresh, and it can't miss an edit or delete.
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Budget Plans',
          style: TextStyle(color: Color(0xFF111827), fontSize: 17, fontWeight: FontWeight.w600),
        ),
        iconTheme: const IconThemeData(color: Color(0xFF111827)),
      ),
      body: _buildBody(),
      floatingActionButton: FloatingActionButton(
        onPressed: _create,
        tooltip: 'New plan',
        backgroundColor: const Color(0xFF111827),
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _plans.isEmpty) {
      return ShimmerPlaceholder(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
          itemCount: 5,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, __) => const _PlanCardSkeleton(),
        ),
      );
    }
    if (_error != null && _plans.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.wifi_off_outlined, size: 48, color: Color(0xFF9CA3AF)),
            const SizedBox(height: 12),
            const Text('Could not load budget plans',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Color(0xFF374151))),
            const SizedBox(height: 4),
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
            const SizedBox(height: 16),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_plans.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.savings_outlined, size: 48, color: Color(0xFF9CA3AF)),
              SizedBox(height: 12),
              Text('No budget plans yet',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Color(0xFF374151))),
              SizedBox(height: 4),
              Text(
                'Plan the cost of something ahead of time — a trip, a purchase, an event — and keep it for later.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
        itemCount: _plans.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) => _PlanCard(plan: _plans[i], onTap: () => _open(_plans[i])),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final BudgetPlan plan;
  final VoidCallback onTap;

  const _PlanCard({required this.plan, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final byline = [
      '${plan.itemCount} ${plan.itemCount == 1 ? 'item' : 'items'}',
      if (plan.createdByName != null) plan.createdByName!,
    ].join(' · ');
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF111827)),
                    ),
                    const SizedBox(height: 2),
                    Text(byline, style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
                    if (plan.notes.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        plan.notes,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                formatMoney(plan.currency, plan.total),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF111827)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanCardSkeleton extends StatelessWidget {
  const _PlanCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 140, height: 14),
              SizedBox(height: 8),
              ShimmerBox(width: 90, height: 11),
            ],
          ),
          ShimmerBox(width: 70, height: 14),
        ],
      ),
    );
  }
}
