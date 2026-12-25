import 'package:flutter/material.dart';
import '../api/category_api.dart';
import '../api/payment_method_api.dart';
import '../api/transaction_api.dart';
import '../config.dart';
import '../models/category.dart';
import '../models/payment_method.dart';
import '../models/transaction.dart';
import '../utils/drive_image.dart';
import '../utils/number_format.dart';
import '../utils/receipt_file.dart';
import '../widgets/pdf_receipt.dart';
import 'transaction_form_screen.dart';

class TransactionDetailScreen extends StatefulWidget {
  final Transaction transaction;
  final TransactionApi api;

  const TransactionDetailScreen({
    super.key,
    required this.transaction,
    required this.api,
  });

  @override
  State<TransactionDetailScreen> createState() => _TransactionDetailScreenState();
}

class _TransactionDetailScreenState extends State<TransactionDetailScreen> {
  late final CategoryApi _categoryApi;
  late final PaymentMethodApi _paymentMethodApi;
  List<Category> _categories = [];
  List<PaymentMethod> _paymentMethods = [];

  @override
  void initState() {
    super.initState();
    _categoryApi = CategoryApi(AppConfig.baseUrl);
    _paymentMethodApi = PaymentMethodApi(AppConfig.baseUrl);
    _loadCategories();
    _loadPaymentMethods();
  }

  Future<void> _loadCategories() async {
    try {
      final cats = await _categoryApi.list();
      if (mounted) setState(() => _categories = cats);
    } catch (_) {
      // Item category labels just stay hidden if this fails.
    }
  }

  Future<void> _loadPaymentMethods() async {
    try {
      final methods = await _paymentMethodApi.list();
      if (mounted) setState(() => _paymentMethods = methods);
    } catch (_) {
      // Payment method row just stays hidden if this fails.
    }
  }

  Map<int, Category> get _categoriesById => {for (final c in _categories) c.id: c};

  PaymentMethod? get _paymentMethod {
    final id = widget.transaction.paymentMethodId;
    if (id == null) return null;
    for (final m in _paymentMethods) {
      if (m.id == id) return m;
    }
    return null;
  }

  Future<void> _delete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: const Text('Are you sure you want to delete this transaction?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.api.delete(widget.transaction.id);
    if (context.mounted) Navigator.pop(context, 'deleted');
  }

  @override
  Widget build(BuildContext context) {
    final transaction = widget.transaction;
    final isIncome = transaction.type == 'income';
    final isExpense = transaction.type == 'expense';
    final amountColor = isIncome
        ? const Color(0xFF16A34A)
        : isExpense
            ? const Color(0xFFDC2626)
            : const Color(0xFF2563EB);

    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Transaction',
          style: TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        iconTheme: const IconThemeData(color: Color(0xFF111827)),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => TransactionFormScreen(
                    api: widget.api,
                    transaction: transaction,
                  ),
                ),
              );
              if (result == true && context.mounted) {
                Navigator.pop(context, 'updated');
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
            onPressed: () => _delete(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                Text(
                  transaction.displayName,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  '${isIncome ? '+' : isExpense ? '-' : '↔'} ${transaction.currency} ${_formatAmount(transaction.amount)}',
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    color: amountColor,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: amountColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    transaction.type[0].toUpperCase() +
                        transaction.type.substring(1),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: amountColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (transaction.receiptImageUrl != null) ...[
            const SizedBox(height: 12),
            _buildReceiptImage(context, transaction.receiptImageUrl!),
          ],
          const SizedBox(height: 12),
          _infoCard([
            if (transaction.transactionDate != null)
              _row('Date', transaction.transactionDate!),
            _row('Source', transaction.source),
            if (transaction.createdByName != null)
              _row('Added by', transaction.createdByName!),
            _row('Currency', transaction.currency),
            for (final a in transaction.otherAmounts)
              _row('Also in ${a.currency}', formatAmountForInput(a.amount)),
            _row('Spending Type', transaction.spendingType == 'living_cost'
                ? 'Living Cost'
                : 'One-time'),
            _row('Importance', '${transaction.importanceLevel}/5'),
            if (_paymentMethod != null)
              _row('Payment Method', _paymentMethod!.label),
          ]),
          if (transaction.items.isNotEmpty) ...[
            const SizedBox(height: 12),
            _sectionTitle('Items'),
            const SizedBox(height: 8),
            _infoCard(transaction.items.map((item) => _itemRow(transaction, item)).toList()),
          ],
        ],
      ),
    );
  }

  Widget _buildReceiptImage(BuildContext context, String driveUrl) {
    if (widget.transaction.receiptIsPdf) {
      return PdfReceiptBanner(onTap: () => openReceiptUrl(context, driveUrl));
    }
    final src = driveImageSrc(driveUrl);
    if (src == null) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.black,
          insetPadding: const EdgeInsets.all(12),
          child: InteractiveViewer(
            child: Image.network(src, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          src,
          height: 160,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _infoCard(List<Widget> rows) => Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: rows),
      );

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF6B7280),
            letterSpacing: 0.5,
          ),
        ),
      );

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 14,
                color: Color(0xFF6B7280),
              ),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: Color(0xFF111827),
              ),
            ),
          ],
        ),
      );

  // Read-only: an item's category is edited from the Edit Transaction page,
  // not from here.
  Widget _itemRow(Transaction transaction, TransactionItem item) {
    final category = item.categoryId != null ? _categoriesById[item.categoryId] : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.quantity > 1
                      ? '${item.description} ×${item.quantity}'
                      : item.description,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF111827)),
                ),
                const SizedBox(height: 3),
                Text(
                  category != null ? category.label : 'Uncategorized',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: category != null
                        ? const Color(0xFF2563EB)
                        : const Color(0xFF9CA3AF),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${transaction.currency} ${_formatAmount(item.amount)}',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: Color(0xFF111827),
            ),
          ),
        ],
      ),
    );
  }

  String _formatAmount(double amount) {
    if (amount >= 1000000) {
      return '${(amount / 1000000).toStringAsFixed(2)}M';
    }
    return addThousandsSeparators(amount.toStringAsFixed(0));
  }
}
