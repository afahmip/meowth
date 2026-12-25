import 'dart:async';

import 'package:flutter/material.dart';
import '../api/category_api.dart';
import '../api/transaction_api.dart';
import '../config.dart';
import '../models/category.dart';
import '../models/transaction.dart';
import '../widgets/shimmer_placeholder.dart';
import '../widgets/transaction_card.dart';
import 'budget_plans_screen.dart';
import 'categories_screen.dart';
import 'payment_methods_screen.dart';
import 'pending_receipts_screen.dart';
import 'profile_screen.dart';
import 'receipt_upload_screen.dart';
import 'summary_screen.dart';
import 'transaction_detail_screen.dart';
import 'transaction_form_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _pageSize = 30;

  late final TransactionApi _api;
  late final CategoryApi _categoryApi;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  List<Transaction> _transactions = [];
  List<Category> _categories = [];
  Map<int, Category> _categoriesById = {};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  int? _filterCategoryId;
  String? _filterType;
  DateTime? _filterFrom;
  DateTime? _filterTo;

  bool get _hasActiveFilters =>
      _filterCategoryId != null || _filterType != null || _filterFrom != null || _filterTo != null;

  @override
  void initState() {
    super.initState();
    _api = TransactionApi(AppConfig.baseUrl);
    _categoryApi = CategoryApi(AppConfig.baseUrl);
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), _load);
  }

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _openFilterSheet() async {
    final result = await showModalBottomSheet<_TransactionFilters>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _FilterSheet(
        categories: _categories,
        initial: _TransactionFilters(
          categoryId: _filterCategoryId,
          type: _filterType,
          from: _filterFrom,
          to: _filterTo,
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      _filterCategoryId = result.categoryId;
      _filterType = result.type;
      _filterFrom = result.from;
      _filterTo = result.to;
    });
    _load();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      _loadMore();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _api.list(
          limit: _pageSize,
          categoryId: _filterCategoryId?.toString(),
          type: _filterType,
          from: _filterFrom == null ? null : _fmtDate(_filterFrom!),
          to: _filterTo == null ? null : _fmtDate(_filterTo!),
          keyword: _searchController.text.trim(),
        ),
        _categoryApi.list(),
      ]);
      final page = results[0] as TransactionPage;
      final cats = results[1] as List<Category>;
      setState(() {
        _transactions = page.items;
        _hasMore = page.hasMore;
        _categories = cats;
        _categoriesById = {for (final c in cats) c.id: c};
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    try {
      final page = await _api.list(
        limit: _pageSize,
        offset: _transactions.length,
        categoryId: _filterCategoryId?.toString(),
        type: _filterType,
        from: _filterFrom == null ? null : _fmtDate(_filterFrom!),
        to: _filterTo == null ? null : _fmtDate(_filterTo!),
        keyword: _searchController.text.trim(),
      );
      setState(() {
        _transactions = [..._transactions, ...page.items];
        _hasMore = page.hasMore;
      });
    } catch (_) {
      // Leave _hasMore as-is so scrolling near the bottom again retries.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Transactions',
          style: TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Search transactions',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFFF3F4F6),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Stack(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: _hasActiveFilters ? const Color(0xFF111827) : const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: IconButton(
                        icon: Icon(
                          Icons.tune,
                          size: 20,
                          color: _hasActiveFilters ? Colors.white : const Color(0xFF111827),
                        ),
                        tooltip: 'Filter',
                        onPressed: _openFilterSheet,
                      ),
                    ),
                    if (_hasActiveFilters)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Color(0xFFDC2626),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        // Compact so the six icons leave the title the room it had with five.
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.sell_outlined, color: Color(0xFF111827)),
            tooltip: 'Categories',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CategoriesScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.credit_card_outlined, color: Color(0xFF111827)),
            tooltip: 'Payment Methods',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PaymentMethodsScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.savings_outlined, color: Color(0xFF111827)),
            tooltip: 'Budget Plans',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BudgetPlansScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.pending_actions_outlined, color: Color(0xFF111827)),
            tooltip: 'Pending Receipts',
            onPressed: () async {
              final result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(builder: (_) => const PendingReceiptsScreen()),
              );
              if (result == true) _load();
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.donut_large_outlined, color: Color(0xFF111827)),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SummaryScreen()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.person_outline, color: Color(0xFF111827)),
            tooltip: 'Profile',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProfileScreen()),
              );
            },
          ),
          if (AppConfig.env == Env.local)
            Container(
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'LOCAL',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFD97706),
                ),
              ),
            ),
        ],
      ),
      body: _buildBody(),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton(
            heroTag: 'scan-receipt-fab',
            mini: true,
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF111827),
            elevation: 2,
            onPressed: () async {
              final result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => const ReceiptUploadScreen(),
                ),
              );
              if (result == true) _load();
            },
            child: const Icon(Icons.document_scanner_outlined),
          ),
          const SizedBox(height: 12),
          FloatingActionButton(
            heroTag: 'add-transaction-fab',
            onPressed: () async {
              final result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => TransactionFormScreen(api: _api),
                ),
              );
              if (result == true) _load();
            },
            backgroundColor: const Color(0xFF111827),
            child: const Icon(Icons.add, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _transactions.isEmpty) {
      return ShimmerPlaceholder(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: 8,
          itemBuilder: (_, __) => const TransactionCardSkeleton(),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.wifi_off_outlined,
                size: 48, color: Color(0xFF9CA3AF)),
            const SizedBox(height: 12),
            Text(
              'Could not load transactions',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Color(0xFF374151),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _error!,
              style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_transactions.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.receipt_long_outlined,
                size: 48, color: Color(0xFF9CA3AF)),
            const SizedBox(height: 12),
            const Text(
              'No transactions yet',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Color(0xFF374151),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Tap + to add your first transaction',
              style: TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: _transactions.length + (_hasMore ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= _transactions.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          return TransactionCard(
            transaction: _transactions[i],
            categoriesById: _categoriesById,
            onTap: () async {
              await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) => TransactionDetailScreen(
                    transaction: _transactions[i],
                    api: _api,
                  ),
                ),
              );
              _load();
            },
          );
        },
      ),
    );
  }
}

class _TransactionFilters {
  final int? categoryId;
  final String? type;
  final DateTime? from;
  final DateTime? to;

  const _TransactionFilters({this.categoryId, this.type, this.from, this.to});
}

class _FilterSheet extends StatefulWidget {
  final List<Category> categories;
  final _TransactionFilters initial;

  const _FilterSheet({required this.categories, required this.initial});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late int? _categoryId;
  late String? _type;
  late DateTime? _from;
  late DateTime? _to;

  @override
  void initState() {
    super.initState();
    _categoryId = widget.initial.categoryId;
    _type = widget.initial.type;
    _from = widget.initial.from;
    _to = widget.initial.to;
  }

  Future<void> _pickDate(bool isFrom) async {
    final initial = (isFrom ? _from : _to) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _from = picked;
      } else {
        _to = picked;
      }
    });
  }

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Filter',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF111827),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _categoryId = null;
                    _type = null;
                    _from = null;
                    _to = null;
                  }),
                  child: const Text('Clear'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _label('Type'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                _choiceChip('All', _type == null, () => setState(() => _type = null)),
                for (final t in const ['expense', 'income', 'transfer'])
                  _choiceChip(
                    t[0].toUpperCase() + t.substring(1),
                    _type == t,
                    () => setState(() => _type = t),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _label('Category'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _choiceChip('All', _categoryId == null, () => setState(() => _categoryId = null)),
                for (final c in widget.categories)
                  _choiceChip(
                    c.label,
                    _categoryId == c.id,
                    () => setState(() => _categoryId = c.id),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _label('Date range'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _dateChip('From', _from, () => _pickDate(true))),
                const SizedBox(width: 8),
                Expanded(child: _dateChip('To', _to, () => _pickDate(false))),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(
                  context,
                  _TransactionFilters(categoryId: _categoryId, type: _type, from: _from, to: _to),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF111827),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                child: const Text('Apply'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Color(0xFF374151),
        ),
      );

  Widget _choiceChip(String label, bool selected, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF111827) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? const Color(0xFF111827) : const Color(0xFFE5E7EB),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: selected ? Colors.white : const Color(0xFF374151),
            ),
          ),
        ),
      );

  Widget _dateChip(String label, DateTime? date, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 2),
            Text(
              date == null ? 'Any' : _fmtDate(date),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF111827),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
