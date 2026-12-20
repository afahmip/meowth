import 'package:flutter/material.dart';
import '../models/transaction.dart';
import '../utils/currencies.dart';
import '../utils/number_format.dart';

// Lets a transaction carry the same total in other currencies — e.g. a
// receipt that prints "AED 50.00 / USD 13.61". Shared by the transaction form
// and the scanned-receipt review cards. It reports every change as the rows
// that are filled in; rows still empty are left out, and duplicates of the
// main currency are dropped on save (see cleanOtherAmounts).
class OtherAmountsEditor extends StatefulWidget {
  final List<TransactionAmount> initial;
  final String primaryCurrency;
  final ValueChanged<List<TransactionAmount>> onChanged;

  const OtherAmountsEditor({
    super.key,
    required this.initial,
    required this.primaryCurrency,
    required this.onChanged,
  });

  @override
  State<OtherAmountsEditor> createState() => _OtherAmountsEditorState();
}

class _AmountRow {
  // Stable identity, so removing a row keeps the remaining rows' controllers.
  final Key key = UniqueKey();
  String currency;
  final TextEditingController controller;

  _AmountRow(this.currency, double amount)
      : controller = TextEditingController(
          text: amount > 0 ? formatAmountForInput(amount) : '',
        );
}

class _OtherAmountsEditorState extends State<OtherAmountsEditor> {
  late final List<_AmountRow> _rows;

  @override
  void initState() {
    super.initState();
    _rows = [for (final a in widget.initial) _AmountRow(a.currency, a.amount)];
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.controller.dispose();
    }
    super.dispose();
  }

  // Currencies a given row can still pick: not the main one and not one
  // another row already uses — plus its own current value, so it never
  // disappears from its own dropdown.
  List<String> _optionsFor(_AmountRow row) {
    final taken = {
      widget.primaryCurrency,
      for (final r in _rows)
        if (r != row) r.currency,
    };
    return [
      for (final c in supportedCurrencies)
        if (c == row.currency || !taken.contains(c)) c,
      if (!supportedCurrencies.contains(row.currency)) row.currency,
    ];
  }

  String? get _nextFreeCurrency {
    final taken = {widget.primaryCurrency, for (final r in _rows) r.currency};
    for (final c in supportedCurrencies) {
      if (!taken.contains(c)) return c;
    }
    return null;
  }

  void _emit() {
    widget.onChanged([
      for (final row in _rows)
        if ((parseAmount(row.controller.text) ?? 0) > 0)
          TransactionAmount(
            currency: row.currency,
            amount: parseAmount(row.controller.text)!,
          ),
    ]);
  }

  void _add() {
    final currency = _nextFreeCurrency;
    if (currency == null) return;
    setState(() => _rows.add(_AmountRow(currency, 0)));
    _emit();
  }

  void _remove(_AmountRow row) {
    setState(() => _rows.remove(row));
    row.controller.dispose();
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final row in _rows)
          Padding(
            key: row.key,
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: row.controller,
                    onChanged: (_) => _emit(),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [ThousandsSeparatorInputFormatter()],
                    style: const TextStyle(fontSize: 15, color: Color(0xFF111827)),
                    decoration: _decoration(hint: 'Amount'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: row.currency,
                    isExpanded: true,
                    items: [
                      for (final c in _optionsFor(row))
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => row.currency = v);
                      _emit();
                    },
                    decoration: _decoration(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18, color: Color(0xFF9CA3AF)),
                  tooltip: 'Remove currency',
                  onPressed: () => _remove(row),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        if (_nextFreeCurrency != null)
          TextButton.icon(
            onPressed: _add,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add another currency', style: TextStyle(fontSize: 13)),
          ),
      ],
    );
  }

  InputDecoration _decoration({String? hint}) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF9CA3AF)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF111827)),
        ),
      );
}
