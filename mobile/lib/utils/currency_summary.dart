import '../models/summary.dart';
import '../models/transaction.dart';

// What a transaction comes to in [currency]: its own amount if that is its
// currency, otherwise the total it also carries in it. Null when it has
// neither. Nothing is converted.
double? amountIn(Transaction t, String currency) {
  if (t.currency.toUpperCase() == currency) return t.amount;
  for (final a in t.otherAmounts) {
    if (a.currency.toUpperCase() == currency) return a.amount;
  }
  return null;
}

// The summary of [transactions] counting only amounts in [currency], grouped
// the way [base] is (by transaction or by item category). [leftOut] is how many
// expenses would have counted but have no amount in that currency.
//
// [base] is the server's summary of the same period, which names the
// categories.
({TransactionSummary summary, int leftOut}) summarizeIn(
  String currency, {
  required TransactionSummary base,
  required List<Transaction> transactions,
}) {
  final byItems = base.mode == 'items';
  final sums = <int?, double>{};
  var leftOut = 0;

  void add(int? categoryId, double amount) {
    sums[categoryId] = (sums[categoryId] ?? 0) + amount;
  }

  for (final t in transactions) {
    if (t.type != 'expense' || (byItems && t.items.isEmpty)) continue;

    final amount = amountIn(t, currency);
    if (amount == null) {
      leftOut++;
    } else if (!byItems) {
      add(t.categoryId, amount);
    } else if (t.currency.toUpperCase() == currency) {
      for (final item in t.items) {
        add(item.categoryId, item.amount);
      }
    } else if (t.amount != 0) {
      // Items are only priced in the transaction's own currency, so they are
      // scaled by the rate its two totals imply.
      for (final item in t.items) {
        add(item.categoryId, item.amount * amount / t.amount);
      }
    } else {
      leftOut++;
    }
  }

  final total = sums.values.fold(0.0, (sum, v) => sum + v);
  final named = {for (final c in base.categories) c.categoryId: c};
  final categories = [
    for (final e in sums.entries)
      CategorySummary(
        categoryId: e.key,
        categoryName: named[e.key]?.categoryName ?? 'Uncategorized',
        categoryEmoji: named[e.key]?.categoryEmoji ?? '',
        total: e.value,
        percentage: total > 0 ? e.value / total * 100 : 0,
        amounts: [CurrencyAmount(currency: currency, total: e.value)],
      ),
  ]..sort((a, b) => b.total.compareTo(a.total));

  return (
    summary: TransactionSummary(
      from: base.from,
      to: base.to,
      mode: base.mode,
      total: total,
      totals: [if (categories.isNotEmpty) CurrencyAmount(currency: currency, total: total)],
      categories: categories,
    ),
    leftOut: leftOut,
  );
}
