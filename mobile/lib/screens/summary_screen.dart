import 'package:flutter/material.dart';
import '../api/category_api.dart';
import '../api/transaction_api.dart';
import '../config.dart';
import '../models/category.dart';
import '../models/summary.dart';
import '../models/transaction.dart';
import '../utils/currencies.dart';
import '../utils/currency_summary.dart';
import '../utils/number_format.dart';
import '../widgets/shimmer_placeholder.dart';
import '../widgets/storage_percentage_bar.dart';
import '../widgets/transaction_card.dart';
import 'transaction_detail_screen.dart';

const _palette = [
  Color(0xFF2563EB),
  Color(0xFFDC2626),
  Color(0xFF16A34A),
  Color(0xFFD97706),
  Color(0xFF7C3AED),
  Color(0xFFDB2777),
  Color(0xFF0891B2),
  Color(0xFF65A30D),
];

const _monthNames = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

typedef _Period = ({int year, int month});

// Each "month" here is a fixed billing cycle: the 25th of the previous
// calendar month through the 24th of the named month — matching the
// service's defaultSummaryRange (service/internal/handler/transactions.go).
DateTime _periodStart(_Period p) => DateTime(p.year, p.month - 1, 25);
DateTime _periodEnd(_Period p) => DateTime(p.year, p.month, 24);

_Period _periodForDate(DateTime d) {
  if (d.day >= 25) {
    final next = DateTime(d.year, d.month + 1);
    return (year: next.year, month: next.month);
  }
  return (year: d.year, month: d.month);
}

_Period _shiftPeriod(_Period p, int delta) {
  final d = DateTime(p.year, p.month + delta);
  return (year: d.year, month: d.month);
}

String _periodRangeLabel(_Period p) {
  final start = _periodStart(p);
  final end = _periodEnd(p);
  return '${_monthNames[start.month - 1]} ${start.day} – ${_monthNames[end.month - 1]} ${end.day}';
}

// How the transaction list is ordered. newest is the order the server sends;
// the others go by a transaction's own (primary) amount.
enum _ListSort {
  newest('Newest'),
  amountHigh('Highest amount'),
  amountLow('Lowest amount');

  final String label;

  const _ListSort(this.label);
}

// Every currency a transaction shows: its own, and any it also carries.
Set<String> _currenciesOf(Transaction t) => {
      t.currency.toUpperCase(),
      for (final a in t.otherAmounts) a.currency.toUpperCase(),
    };

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key});

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  late final TransactionApi _api;
  late final CategoryApi _categoryApi;

  DateTime? _from;
  DateTime? _to;
  late _Period _period;
  String _mode = 'transactions';
  TransactionSummary? _summary;
  List<Transaction> _transactions = [];
  Map<int, Category> _categoriesById = {};
  String? _selectedCategoryKey;
  // Null shows every currency.
  String? _currencyFilter;
  // Null totals each expense in its own currency, as the server's summary does.
  String? _sumCurrency;
  _ListSort _sort = _ListSort.newest;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = TransactionApi(AppConfig.baseUrl);
    _categoryApi = CategoryApi(AppConfig.baseUrl);
    _period = _periodForDate(DateTime.now());
    _from = _periodStart(_period);
    _to = _periodEnd(_period);
    _loadCategories();
    _load();
  }

  Future<void> _loadCategories() async {
    try {
      final cats = await _categoryApi.list();
      setState(() => _categoriesById = {for (final c in cats) c.id: c});
    } catch (_) {
      // Category emojis are a nice-to-have on this screen — leave the map
      // empty and let cards fall back to their plain icon.
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _categoryKey(int? categoryId) => categoryId?.toString() ?? 'none';

  // A category or period can mix currencies (e.g. a mostly-IDR month with
  // one USD purchase), so each one gets its own "CUR amount" chunk rather
  // than being summed together.
  String _formatAmounts(List<CurrencyAmount> amounts) {
    if (amounts.isEmpty) return '0';
    return amounts.map((a) => '${a.currency} ${_formatAmount(a.total)}').join(' + ');
  }

  String _formatAmount(double amount) {
    if (amount >= 1000000) {
      return '${(amount / 1000000).toStringAsFixed(2)}M';
    }
    return addThousandsSeparators(amount.toStringAsFixed(0));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final summary = await _api.summary(
        from: _from == null ? null : _fmt(_from!),
        to: _to == null ? null : _fmt(_to!),
        mode: _mode,
      );
      // This screen filters, searches and sums its transactions on the client,
      // so it needs every one in the period, not just the first page.
      final transactions = <Transaction>[];
      var hasMore = true;
      while (hasMore) {
        final page = await _api.list(
          from: summary.from,
          to: summary.to,
          limit: 200,
          offset: transactions.length,
        );
        transactions.addAll(page.items);
        hasMore = page.hasMore && page.items.isNotEmpty;
      }
      setState(() {
        _summary = summary;
        _from = DateTime.parse(summary.from);
        _to = DateTime.parse(summary.to);
        _transactions = transactions;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  _Period get _currentPeriod => _periodForDate(DateTime.now());

  void _selectPeriod(_Period period) {
    setState(() {
      _period = period;
      _from = _periodStart(period);
      _to = _periodEnd(period);
      _selectedCategoryKey = null;
    });
    _load();
  }

  Future<void> _pickPeriod() async {
    final current = _currentPeriod;
    final options = List.generate(24, (i) => _shiftPeriod(current, -i));
    final selected = await showModalBottomSheet<_Period>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Select Month',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF111827),
                ),
              ),
            ),
            for (final p in options)
              ListTile(
                title: Text('${_monthNames[p.month - 1]} ${p.year}'),
                subtitle: Text(_periodRangeLabel(p)),
                trailing: p == _period
                    ? const Icon(Icons.check, color: Color(0xFF111827))
                    : null,
                onTap: () => Navigator.pop(ctx, p),
              ),
          ],
        ),
      ),
    );
    if (selected != null) _selectPeriod(selected);
  }

  Future<void> _pickDate(bool isFrom) async {
    final initial = (isFrom ? _from : _to) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _from = picked;
      } else {
        _to = picked;
      }
      _selectedCategoryKey = null;
    });
    _load();
  }

  List<Transaction> get _filteredTransactions {
    final kw = _searchController.text.trim().toLowerCase();
    final matchesAmount = amountMatcher(kw);
    final matching = _transactions.where((t) {
      if (_currencyFilter != null && !_currenciesOf(t).contains(_currencyFilter)) {
        return false;
      }
      if (_selectedCategoryKey != null) {
        final matchesCategory = _mode == 'items'
            ? t.items.any((i) => _categoryKey(i.categoryId) == _selectedCategoryKey)
            : _categoryKey(t.categoryId) == _selectedCategoryKey;
        if (!matchesCategory) return false;
      }
      if (kw.isNotEmpty &&
          !'${t.displayName} ${t.source}'.toLowerCase().contains(kw) &&
          // A number also searches the totals, in any currency.
          !(matchesAmount != null &&
              [t.amount, for (final a in t.otherAmounts) a.amount].any(matchesAmount))) {
        return false;
      }
      return true;
    }).toList();
    return _sorted(matching);
  }

  // Equal amounts keep the order they came in (newest first), which
  // List.sort alone doesn't promise.
  List<Transaction> _sorted(List<Transaction> txns) {
    if (_sort == _ListSort.newest) return txns;
    final direction = _sort == _ListSort.amountHigh ? -1 : 1;
    final indexed = txns.indexed.toList()
      ..sort((a, b) {
        final byAmount = a.$2.amount.compareTo(b.$2.amount) * direction;
        return byAmount != 0 ? byAmount : a.$1.compareTo(b.$1);
      });
    return [for (final (_, t) in indexed) t];
  }

  // Only the currencies found in [transactions], plus the one already picked
  // so it stays selected (and can be cleared) after moving to another period.
  List<String> _currencyChoices(Iterable<Transaction> transactions, String? picked) {
    final present = {
      for (final t in transactions) ..._currenciesOf(t),
      if (picked != null) picked,
    };
    final unlisted = present.where((c) => !supportedCurrencies.contains(c)).toList()..sort();
    return [...supportedCurrencies.where(present.contains), ...unlisted];
  }

  Widget _listControls() {
    return Row(
      children: [
        Expanded(
          child: _controlBox(
            DropdownButton<String?>(
              key: const Key('currency-filter'),
              value: _currencyFilter,
              isExpanded: true,
              items: [
                const DropdownMenuItem(value: null, child: Text('All currencies')),
                for (final c in _currencyChoices(_transactions, _currencyFilter))
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _currencyFilter = v),
              style: _controlStyle,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _controlBox(
            DropdownButton<_ListSort>(
              key: const Key('list-sort'),
              value: _sort,
              isExpanded: true,
              items: [
                for (final sort in _ListSort.values)
                  DropdownMenuItem(value: sort, child: Text(sort.label)),
              ],
              onChanged: (v) => setState(() => _sort = v ?? _sort),
              style: _controlStyle,
            ),
          ),
        ),
      ],
    );
  }

  Widget _sumCurrencyControl() {
    final expenses = _transactions.where((t) => t.type == 'expense');
    return _controlBox(
      DropdownButton<String?>(
        key: const Key('sum-currency'),
        value: _sumCurrency,
        isExpanded: true,
        items: [
          const DropdownMenuItem(value: null, child: Text('Sum: original currencies')),
          for (final c in _currencyChoices(expenses, _sumCurrency))
            DropdownMenuItem(value: c, child: Text('Sum: $c amounts')),
        ],
        onChanged: (v) => setState(() {
          _sumCurrency = v;
          // The picked category may have nothing in this currency.
          _selectedCategoryKey = null;
        }),
        style: _controlStyle,
      ),
    );
  }

  static const _controlStyle = TextStyle(fontSize: 13, color: Color(0xFF111827));

  Widget _controlBox(Widget child) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
        child: DropdownButtonHideUnderline(child: child),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Summary',
          style: TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading && _summary == null) {
      return _buildSkeleton();
    }
    if (_error != null && _summary == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.wifi_off_outlined,
                size: 48, color: Color(0xFF9CA3AF)),
            const SizedBox(height: 12),
            Text(
              'Could not load summary',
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

    var summary = _summary!;
    var leftOut = 0;
    if (_sumCurrency != null) {
      (summary: summary, leftOut: leftOut) =
          summarizeIn(_sumCurrency!, base: summary, transactions: _transactions);
    }
    final colors = List.generate(
      summary.categories.length,
      (i) => _palette[i % _palette.length],
    );
    CategorySummary? selected;
    if (_selectedCategoryKey != null) {
      for (final c in summary.categories) {
        if (_categoryKey(c.categoryId) == _selectedCategoryKey) {
          selected = c;
          break;
        }
      }
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _periodSelector(),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: _dateChip('From', _from, () => _pickDate(true))),
                const SizedBox(width: 8),
                Expanded(child: _dateChip('To', _to, () => _pickDate(false))),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _modeToggle(),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _sumCurrencyControl(),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (selected != null) ...[
                  Text(
                    selected.label,
                    style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  summary.categories.isEmpty
                      ? '0 spent'
                      : '${_formatAmounts(selected?.amounts ?? summary.totals)} spent',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
                if (selected != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${selected.percentage.toStringAsFixed(0)}% of ${_formatAmounts(summary.totals)} total',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                  ),
                ],
                if (leftOut > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    leftOut == 1
                        ? '1 expense has no $_sumCurrency amount and is not counted'
                        : '$leftOut expenses have no $_sumCurrency amount and are not counted',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                  ),
                ],
                const SizedBox(height: 12),
                StoragePercentageBar(
                  categories: summary.categories,
                  colors: colors,
                  selectedCategoryKey: _selectedCategoryKey,
                  onSelect: (key) => setState(() {
                    _selectedCategoryKey = _selectedCategoryKey == key ? null : key;
                  }),
                ),
                const SizedBox(height: 14),
                if (summary.categories.isEmpty)
                  Text(
                    _sumCurrency == null
                        ? 'No expenses in this period'
                        : 'No $_sumCurrency expenses in this period',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < summary.categories.length; i++)
                        _categoryTag(summary.categories[i], colors[i]),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Search transactions',
                prefixIcon: const Icon(Icons.search, size: 20),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _listControls(),
          ),
          const SizedBox(height: 8),
          _buildTransactionList(),
        ],
      ),
    );
  }

  Widget _buildSkeleton() {
    return ShimmerPlaceholder(
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ShimmerBox(
              width: double.infinity,
              height: 48,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: ShimmerBox(
                    width: double.infinity,
                    height: 48,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ShimmerBox(
                    width: double.infinity,
                    height: 48,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ShimmerBox(
              width: double.infinity,
              height: 40,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ShimmerBox(width: 100, height: 22),
                const SizedBox(height: 12),
                ShimmerBox(
                  width: double.infinity,
                  height: 22,
                  borderRadius: BorderRadius.circular(11),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final w in [90.0, 110.0, 70.0, 100.0])
                      ShimmerBox(width: w, height: 26, borderRadius: BorderRadius.circular(20)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ShimmerBox(
              width: double.infinity,
              height: 44,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < 4; i++) const TransactionCardSkeleton(),
        ],
      ),
    );
  }

  Widget _periodSelector() {
    final atCurrent = _period == _currentPeriod;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left, color: Color(0xFF111827)),
            onPressed: () => _selectPeriod(_shiftPeriod(_period, -1)),
            visualDensity: VisualDensity.compact,
          ),
          Expanded(
            child: GestureDetector(
              onTap: _pickPeriod,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_monthNames[_period.month - 1]} ${_period.year}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF111827),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    _periodRangeLabel(_period),
                    style: const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right, color: Color(0xFF111827)),
            onPressed: atCurrent ? null : () => _selectPeriod(_shiftPeriod(_period, 1)),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _dateChip(String label, DateTime? date, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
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
              date == null ? '-' : _fmt(date),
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

  Widget _modeToggle() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFE5E7EB),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final m in const ['transactions', 'items'])
            Expanded(
              child: GestureDetector(
                onTap: () {
                  if (_mode == m) return;
                  setState(() {
                    _mode = m;
                    _selectedCategoryKey = null;
                  });
                  _load();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: _mode == m ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: _mode == m
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 3,
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    m == 'transactions' ? 'Transactions' : 'Items',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _mode == m
                          ? const Color(0xFF111827)
                          : const Color(0xFF6B7280),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _categoryTag(CategorySummary c, Color color) {
    final key = _categoryKey(c.categoryId);
    final selected = _selectedCategoryKey == key;
    return GestureDetector(
      onTap: () => setState(() {
        _selectedCategoryKey = selected ? null : key;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.12) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? color : const Color(0xFFE5E7EB),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              '${c.label} ${c.percentage.toStringAsFixed(0)}%',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Color(0xFF374151),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransactionList() {
    final txns = _filteredTransactions;
    if (txns.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            'No matching transactions',
            style: TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final t in txns)
          TransactionCard(
            transaction: t,
            categoriesById: _categoriesById,
            onTap: () async {
              await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      TransactionDetailScreen(transaction: t, api: _api),
                ),
              );
              _load();
            },
          ),
      ],
    );
  }
}
