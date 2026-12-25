import 'package:flutter/material.dart';
import '../models/receipt.dart';
import '../utils/number_format.dart';

// What the user picked in the receipt-items sheet: the items to put on the
// transaction, and whether they replace the ones already there or join them.
class ReceiptItemsChoice {
  final List<ReceiptItemDraft> items;
  final bool replace;

  const ReceiptItemsChoice({required this.items, required this.replace});
}

// Which purchase on a scanned receipt most likely belongs to a transaction
// that's already saved. A receipt can list several (a statement, an order
// history), so rank them: ones that actually have line items first, then
// ones in the transaction's currency, then the closest total. Returns an
// index into [candidates], or -1 when there are none.
int bestReceiptMatch(
  List<ReceiptTransactionDraft> candidates, {
  required double amount,
  required String currency,
}) {
  var best = -1;
  var bestKey = <num>[];
  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    final key = <num>[
      c.items.isEmpty ? 1 : 0,
      c.currency.toUpperCase() == currency.toUpperCase() ? 0 : 1,
      (c.amount - amount).abs(),
    ];
    if (best == -1 || _lessThan(key, bestKey)) {
      best = i;
      bestKey = key;
    }
  }
  return best;
}

bool _lessThan(List<num> a, List<num> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

// Whether a receipt's total disagrees with the transaction it's being applied
// to — worth flagging, since it can mean the wrong purchase was picked. Only
// comparable when both are in the same currency.
bool receiptTotalDiffers(
  ReceiptTransactionDraft receipt, {
  required double amount,
  required String currency,
}) =>
    receipt.currency.toUpperCase() == currency.toUpperCase() &&
    (receipt.amount - amount).abs() > 0.005;

// Shows what the analyzer read off a receipt that was just attached to a
// transaction, and lets the user choose what to do with its items. Resolves
// to null when dismissed.
Future<ReceiptItemsChoice?> showReceiptItemsSheet(
  BuildContext context, {
  required List<ReceiptTransactionDraft> candidates,
  required double transactionAmount,
  required String transactionCurrency,
  required bool hasExistingItems,
}) {
  return showModalBottomSheet<ReceiptItemsChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _ReceiptItemsSheet(
      candidates: candidates,
      transactionAmount: transactionAmount,
      transactionCurrency: transactionCurrency,
      hasExistingItems: hasExistingItems,
    ),
  );
}

class _ReceiptItemsSheet extends StatefulWidget {
  final List<ReceiptTransactionDraft> candidates;
  final double transactionAmount;
  final String transactionCurrency;
  final bool hasExistingItems;

  const _ReceiptItemsSheet({
    required this.candidates,
    required this.transactionAmount,
    required this.transactionCurrency,
    required this.hasExistingItems,
  });

  @override
  State<_ReceiptItemsSheet> createState() => _ReceiptItemsSheetState();
}

class _ReceiptItemsSheetState extends State<_ReceiptItemsSheet> {
  late int _selected;
  bool _replace = true;

  @override
  void initState() {
    super.initState();
    _selected = bestReceiptMatch(
      widget.candidates,
      amount: widget.transactionAmount,
      currency: widget.transactionCurrency,
    );
  }

  ReceiptTransactionDraft get _current => widget.candidates[_selected];

  String _money(String currency, double amount) =>
      '$currency ${formatAmountForInput(amount, alwaysShowDecimals: true)}';

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final differs = receiptTotalDiffers(
      current,
      amount: widget.transactionAmount,
      currency: widget.transactionCurrency,
    );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Items found on the receipt',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF111827)),
              ),
              const SizedBox(height: 4),
              Text(
                widget.candidates.length > 1
                    ? 'The receipt lists ${widget.candidates.length} purchases — pick the one for this transaction.'
                    : 'Read from the receipt you just attached.',
                style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (widget.candidates.length > 1) ...[
                      for (var i = 0; i < widget.candidates.length; i++) _candidateTile(i),
                      const SizedBox(height: 8),
                    ],
                    for (final item in current.items) _itemLine(item),
                    const Divider(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Receipt total',
                            style: TextStyle(fontSize: 13, color: Color(0xFF6B7280))),
                        Text(
                          _money(current.currency, current.amount),
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF111827)),
                        ),
                      ],
                    ),
                    if (differs)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'This transaction is ${_money(widget.transactionCurrency, widget.transactionAmount)} — '
                          'the totals differ, so check this is the right purchase.',
                          style: const TextStyle(fontSize: 12, color: Color(0xFFB45309)),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.hasExistingItems) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: true, label: Text('Replace current items')),
                      ButtonSegment(value: false, label: Text('Add to current items')),
                    ],
                    selected: {_replace},
                    onSelectionChanged: (s) => setState(() => _replace = s.first),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF111827),
                        side: const BorderSide(color: Color(0xFFE5E7EB)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Keep my items'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(
                        context,
                        ReceiptItemsChoice(items: current.items, replace: _replace),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF111827),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Use these items'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _candidateTile(int index) {
    final c = widget.candidates[index];
    final selected = index == _selected;
    final label = c.merchant.isNotEmpty ? c.merchant : 'Purchase ${index + 1}';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected ? const Color(0xFF111827) : const Color(0xFFE5E7EB),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: ListTile(
        dense: true,
        onTap: () => setState(() => _selected = index),
        leading: Icon(
          selected ? Icons.check_circle : Icons.circle_outlined,
          size: 20,
          color: selected ? const Color(0xFF111827) : const Color(0xFF9CA3AF),
        ),
        title: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        subtitle: Text(
          [
            _money(c.currency, c.amount),
            if (c.transactionDate != null) c.transactionDate!,
            '${c.items.length} ${c.items.length == 1 ? 'item' : 'items'}',
          ].join(' · '),
          style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
        ),
      ),
    );
  }

  Widget _itemLine(ReceiptItemDraft item) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              item.description,
              style: const TextStyle(fontSize: 14, color: Color(0xFF111827)),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${item.quantity} × ${formatAmountForInput(item.amount, alwaysShowDecimals: true)}',
            style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
          ),
        ],
      ),
    );
  }
}
