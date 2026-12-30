import 'transaction.dart';

class ReceiptItemDraft {
  final String description;
  final double amount;
  final int quantity;
  final int? categoryId;

  const ReceiptItemDraft({
    required this.description,
    required this.amount,
    this.quantity = 1,
    this.categoryId,
  });

  factory ReceiptItemDraft.fromJson(Map<String, dynamic> j) => ReceiptItemDraft(
        description: j['description'] ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        categoryId: j['category_id'],
      );
}

class ReceiptTransactionDraft {
  final String merchant;
  final double amount;
  final String currency;
  final List<TransactionAmount> otherAmounts;
  final String? transactionDate;
  final String type;
  final String? notes;
  final int? categoryId;
  // Null when the receipt didn't say how it was paid.
  final int? paymentMethodId;
  final String spendingType;
  final int importanceLevel;
  final List<ReceiptItemDraft> items;

  const ReceiptTransactionDraft({
    required this.merchant,
    required this.amount,
    required this.currency,
    this.otherAmounts = const [],
    this.transactionDate,
    required this.type,
    this.notes,
    this.categoryId,
    this.paymentMethodId,
    this.spendingType = 'one_time',
    this.importanceLevel = 3,
    this.items = const [],
  });

  factory ReceiptTransactionDraft.fromJson(Map<String, dynamic> j) =>
      ReceiptTransactionDraft(
        merchant: j['merchant'] ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        currency: j['currency'] ?? 'AED',
        otherAmounts: (j['other_amounts'] as List? ?? [])
            .map((e) => TransactionAmount.fromJson(e))
            .toList(),
        transactionDate: j['transaction_date'],
        type: j['type'] ?? 'expense',
        notes: j['notes'],
        categoryId: j['category_id'],
        paymentMethodId: j['payment_method_id'],
        spendingType: j['spending_type'] ?? 'one_time',
        importanceLevel: (j['importance_level'] as num?)?.toInt() ?? 3,
        items: (j['items'] as List? ?? [])
            .map((e) => ReceiptItemDraft.fromJson(e))
            .toList(),
      );
}

// What attaching a receipt to an existing transaction came back with. When
// the upload asked for the receipt to be read, [transactions] holds every
// purchase found on it (a statement can list several) — or, if reading it
// failed after the file was attached, [error] says why.
class ReceiptAnalysis {
  final int receiptId;
  final List<ReceiptTransactionDraft> transactions;
  final String? error;

  const ReceiptAnalysis({
    required this.receiptId,
    this.transactions = const [],
    this.error,
  });

  factory ReceiptAnalysis.fromJson(Map<String, dynamic> j) => ReceiptAnalysis(
        receiptId: j['id'],
        transactions: (j['transactions'] as List? ?? [])
            .map((e) => ReceiptTransactionDraft.fromJson(e))
            .toList(),
        error: j['analysis_error'],
      );
}

// The totals a receipt shows in currencies other than [currency], for a
// transaction already saved as [amount] [currency]. The purchase is the one
// that shows that exact total in any of its currencies, or else the only one
// on the receipt. With several and no single answer, nothing is returned
// rather than guessing.
List<TransactionAmount> receiptOtherAmounts(
  List<ReceiptTransactionDraft> purchases, {
  required double amount,
  required String currency,
}) {
  List<TransactionAmount> totals(ReceiptTransactionDraft p) => [
        TransactionAmount(currency: p.currency, amount: p.amount),
        ...p.otherAmounts,
      ];
  final matches = purchases
      .where((p) => totals(p).any((a) =>
          a.currency.toUpperCase() == currency.toUpperCase() &&
          (a.amount - amount).abs() < 0.005))
      .toList();
  final candidates = matches.isEmpty ? purchases : matches;
  if (candidates.length != 1) return const [];
  return cleanOtherAmounts(totals(candidates.single), currency);
}

// One entry from GET /receipts/jobs?batch_id=... — the async upload+analyze
// job behind a single uploaded image (see ReceiptUploadManager). Once
// status is "done", the resulting receipt already shows up via the regular
// GET /receipts list, so this type only carries what's needed to track
// in-flight progress and surface a failure.
class ReceiptJobStatus {
  final int id;
  final String status; // queued | processing | done | failed
  final String? error;
  final int? analyzedReceiptImageId;

  const ReceiptJobStatus({
    required this.id,
    required this.status,
    this.error,
    this.analyzedReceiptImageId,
  });

  bool get isDone => status == 'done';
  bool get isFailed => status == 'failed';

  factory ReceiptJobStatus.fromJson(Map<String, dynamic> j) => ReceiptJobStatus(
        id: j['id'],
        status: j['status'] ?? 'queued',
        error: j['error'],
        analyzedReceiptImageId: j['analyzed_receipt_image_id'],
      );
}

// A previously-analyzed receipt as returned by GET /receipts. transactionIds
// is empty until the drafts are reviewed and saved, which is what makes a
// receipt show up as "pending" / not-yet-saved. A receipt can end up linked
// to more than one transaction — e.g. an order-history screenshot that got
// split into several separate purchases.
class ReceiptListItem {
  final int id;
  final String filename;
  final String? driveUrl;
  final List<int> transactionIds;
  final List<ReceiptTransactionDraft> transactions;
  final String createdAt;

  const ReceiptListItem({
    required this.id,
    required this.filename,
    this.driveUrl,
    this.transactionIds = const [],
    this.transactions = const [],
    required this.createdAt,
  });

  bool get isSaved => transactionIds.isNotEmpty;

  factory ReceiptListItem.fromJson(Map<String, dynamic> j) => ReceiptListItem(
        id: j['id'],
        filename: j['filename'] ?? '',
        driveUrl: j['drive_url'],
        transactionIds: (j['transaction_ids'] as List? ?? [])
            .map((e) => e as int)
            .toList(),
        transactions: (j['transactions'] as List? ?? [])
            .map((e) => ReceiptTransactionDraft.fromJson(e))
            .toList(),
        createdAt: j['created_at'] ?? '',
      );
}
