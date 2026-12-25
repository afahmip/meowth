class TransactionItem {
  final int id;
  final String description;
  final double amount;
  final int quantity;
  final int? categoryId;
  final String createdAt;

  const TransactionItem({
    required this.id,
    required this.description,
    required this.amount,
    this.quantity = 1,
    this.categoryId,
    required this.createdAt,
  });

  factory TransactionItem.fromJson(Map<String, dynamic> j) => TransactionItem(
        id: j['id'],
        description: j['description'] ?? '',
        amount: (j['amount'] as num).toDouble(),
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        categoryId: j['category_id'],
        createdAt: j['created_at'] ?? '',
      );
}

// The same total expressed in another currency, as some receipts print it
// (e.g. "AED 50.00 / USD 13.61"). Informational only: a transaction's own
// amount and currency are what the summary counts.
class TransactionAmount {
  final String currency;
  final double amount;

  const TransactionAmount({required this.currency, required this.amount});

  factory TransactionAmount.fromJson(Map<String, dynamic> j) => TransactionAmount(
        currency: (j['currency'] ?? '').toString().toUpperCase(),
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {'currency': currency, 'amount': amount};
}

// Keeps only the entries worth saving: a positive amount, in a currency other
// than the transaction's own, once per currency. Mirrors what the backend
// enforces, so a half-filled row or a duplicate just drops out instead of
// being rejected.
List<TransactionAmount> cleanOtherAmounts(
  Iterable<TransactionAmount> amounts,
  String primaryCurrency,
) {
  final seen = {primaryCurrency.toUpperCase()};
  return [
    for (final a in amounts)
      if (a.amount > 0 && a.currency.isNotEmpty && seen.add(a.currency.toUpperCase()))
        TransactionAmount(currency: a.currency.toUpperCase(), amount: a.amount),
  ];
}

class Transaction {
  final int id;
  final String source;
  final String? merchant;
  final double amount;
  final String currency;
  final List<TransactionAmount> otherAmounts;
  final String? transactionDate;
  final int? categoryId;
  final String type;
  final String spendingType;
  final int importanceLevel;
  final int? paymentMethodId;
  final int? accountId;
  final int? toAccountId;
  final String? receiptImageUrl;
  // True when the attached receipt is a PDF, which can't be drawn as an image.
  final bool receiptIsPdf;
  final int? createdBy;
  final String? createdByName;
  final String createdAt;
  final List<TransactionItem> items;

  const Transaction({
    required this.id,
    required this.source,
    this.merchant,
    required this.amount,
    required this.currency,
    this.otherAmounts = const [],
    this.transactionDate,
    this.categoryId,
    required this.type,
    this.spendingType = 'one_time',
    this.importanceLevel = 3,
    this.paymentMethodId,
    this.accountId,
    this.toAccountId,
    this.receiptImageUrl,
    this.receiptIsPdf = false,
    this.createdBy,
    this.createdByName,
    required this.createdAt,
    required this.items,
  });

  factory Transaction.fromJson(Map<String, dynamic> j) => Transaction(
        id: j['id'],
        source: j['source'] ?? '',
        merchant: j['merchant'],
        amount: (j['amount'] as num).toDouble(),
        currency: j['currency'] ?? 'AED',
        otherAmounts: (j['other_amounts'] as List? ?? [])
            .map((e) => TransactionAmount.fromJson(e))
            .toList(),
        transactionDate: j['transaction_date'],
        categoryId: j['category_id'],
        type: j['type'] ?? 'expense',
        spendingType: j['spending_type'] ?? 'one_time',
        importanceLevel: (j['importance_level'] as num?)?.toInt() ?? 3,
        paymentMethodId: j['payment_method_id'],
        accountId: j['account_id'],
        toAccountId: j['to_account_id'],
        receiptImageUrl: j['receipt_image_url'],
        receiptIsPdf: j['receipt_is_pdf'] == true,
        createdBy: j['created_by'],
        createdByName: j['created_by_name'],
        createdAt: j['created_at'] ?? '',
        items: (j['items'] as List? ?? [])
            .map((e) => TransactionItem.fromJson(e))
            .toList(),
      );

  String get displayName => merchant?.isNotEmpty == true ? merchant! : source;
}

class TransactionPage {
  final List<Transaction> items;
  final bool hasMore;

  const TransactionPage({required this.items, required this.hasMore});

  factory TransactionPage.fromJson(Map<String, dynamic> j) => TransactionPage(
        items: (j['items'] as List? ?? [])
            .map((e) => Transaction.fromJson(e))
            .toList(),
        hasMore: j['has_more'] ?? false,
      );
}

class TransactionItemInput {
  final String description;
  final double amount;
  final int quantity;
  final int? categoryId;

  const TransactionItemInput({
    required this.description,
    required this.amount,
    this.quantity = 1,
    this.categoryId,
  });

  Map<String, dynamic> toJson() => {
        'description': description,
        'amount': amount,
        'quantity': quantity,
        if (categoryId != null) 'category_id': categoryId,
      };
}

class TransactionInput {
  final String? merchant;
  final double amount;
  final String currency;
  final List<TransactionAmount> otherAmounts;
  final String? transactionDate;
  final String type;
  final String spendingType;
  final int importanceLevel;
  final String source;
  final int? categoryId;
  final int? paymentMethodId;
  final List<TransactionItemInput> items;

  const TransactionInput({
    this.merchant,
    required this.amount,
    required this.currency,
    this.otherAmounts = const [],
    this.transactionDate,
    required this.type,
    this.spendingType = 'one_time',
    this.importanceLevel = 3,
    this.source = 'manual',
    this.categoryId,
    this.paymentMethodId,
    this.items = const [],
  });

  Map<String, dynamic> toJson() => {
        if (merchant != null && merchant!.isNotEmpty) 'merchant': merchant,
        'amount': amount,
        'currency': currency,
        // Always sent, even when empty: on an edit, an empty list is what
        // clears amounts that were there before.
        'other_amounts': cleanOtherAmounts(otherAmounts, currency)
            .map((a) => a.toJson())
            .toList(),
        if (transactionDate != null) 'transaction_date': transactionDate,
        'type': type,
        'spending_type': spendingType,
        'importance_level': importanceLevel,
        'source': source,
        if (categoryId != null) 'category_id': categoryId,
        if (paymentMethodId != null) 'payment_method_id': paymentMethodId,
        if (items.isNotEmpty) 'items': items.map((e) => e.toJson()).toList(),
      };
}
