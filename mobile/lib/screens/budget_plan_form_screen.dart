import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/budget_plan_api.dart';
import '../api/category_api.dart';
import '../config.dart';
import '../models/budget_plan.dart';
import '../models/category.dart';
import '../services/session_manager.dart';
import '../utils/currencies.dart';
import '../utils/number_format.dart';

// A row in the items editor. Its controllers are what the user is typing
// into; [key] keeps a row's state with it when another row above is removed.
class _PlanItemRow {
  final Key key = UniqueKey();
  final TextEditingController descCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;
  int? categoryId;

  _PlanItemRow({
    String description = '',
    int quantity = 1,
    double price = 0,
    this.categoryId,
  })  : descCtrl = TextEditingController(text: description),
        qtyCtrl = TextEditingController(text: quantity.toString()),
        priceCtrl = TextEditingController(text: formatAmountForInput(price));

  int get quantity {
    final q = int.tryParse(qtyCtrl.text.trim()) ?? 1;
    return q < 1 ? 1 : q;
  }

  double get price => parseAmount(priceCtrl.text) ?? 0;
  double get total => price * quantity;

  void dispose() {
    descCtrl.dispose();
    qtyCtrl.dispose();
    priceCtrl.dispose();
  }
}

// Creates a budget plan, or edits one when [plan] is given (it must carry its
// items, i.e. come from BudgetPlanApi.get). Pops with true once saved.
class BudgetPlanFormScreen extends StatefulWidget {
  final BudgetPlan? plan;

  const BudgetPlanFormScreen({super.key, this.plan});

  @override
  State<BudgetPlanFormScreen> createState() => _BudgetPlanFormScreenState();
}

class _BudgetPlanFormScreenState extends State<BudgetPlanFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final BudgetPlanApi _api;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  late String _currency;
  late final List<_PlanItemRow> _rows;
  List<Category> _categories = [];
  bool _saving = false;

  bool get _isEdit => widget.plan != null;

  @override
  void initState() {
    super.initState();
    final plan = widget.plan;
    _api = BudgetPlanApi(AppConfig.baseUrl);
    _nameCtrl = TextEditingController(text: plan?.name ?? '');
    _notesCtrl = TextEditingController(text: plan?.notes ?? '');
    _currency = (plan?.currency ?? SessionManager.instance.preferredCurrency).toUpperCase();
    _rows = [
      for (final item in plan?.items ?? const <BudgetPlanItem>[])
        _PlanItemRow(
          description: item.description,
          quantity: item.quantity,
          price: item.amount,
          categoryId: item.categoryId,
        ),
    ];
    // A new plan opens with a row ready to type into.
    if (_rows.isEmpty) _rows.add(_PlanItemRow());

    CategoryApi(AppConfig.baseUrl).list().then((cats) {
      if (mounted) setState(() => _categories = cats);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  double get _total => _rows.fold(0.0, (sum, r) => sum + r.total);

  void _addRow() => setState(() => _rows.add(_PlanItemRow()));

  void _removeRow(int index) {
    final row = _rows[index];
    setState(() => _rows.removeAt(index));
    row.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    // Rows left without a description are dropped rather than saved as junk.
    // A category the list no longer has (deleted since) is let go too — but
    // only once the list has actually loaded, so a failed load can't wipe
    // every item's category.
    final categoryIds = {for (final c in _categories) c.id};
    final items = [
      for (final r in _rows)
        if (r.descCtrl.text.trim().isNotEmpty)
          BudgetPlanItemInput(
            description: r.descCtrl.text.trim(),
            amount: r.price,
            quantity: r.quantity,
            categoryId: categoryIds.isEmpty || categoryIds.contains(r.categoryId) ? r.categoryId : null,
          ),
    ];
    final input = BudgetPlanInput(
      name: _nameCtrl.text.trim(),
      notes: _notesCtrl.text.trim(),
      currency: _currency,
      items: items,
    );

    setState(() => _saving = true);
    try {
      if (_isEdit) {
        await _api.update(widget.plan!.id, input);
      } else {
        await _api.create(input);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Text(
          _isEdit ? 'Edit Plan' : 'New Plan',
          style: const TextStyle(color: Color(0xFF111827), fontSize: 17, fontWeight: FontWeight.w600),
        ),
        iconTheme: const IconThemeData(color: Color(0xFF111827)),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _label('Name'),
            const SizedBox(height: 8),
            _textField(
              controller: _nameCtrl,
              hint: 'e.g. Trip to Japan',
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Give the plan a name' : null,
            ),
            const SizedBox(height: 16),
            _label('Currency'),
            const SizedBox(height: 8),
            _currencyDropdown(),
            const SizedBox(height: 16),
            _label('Notes'),
            const SizedBox(height: 8),
            _textField(
              controller: _notesCtrl,
              hint: 'Optional',
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _label('Items'),
                TextButton.icon(
                  onPressed: _addRow,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Item', style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _rows.length; i++) KeyedSubtree(key: _rows[i].key, child: _itemRow(i)),
            const SizedBox(height: 16),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Total', style: TextStyle(fontSize: 14, color: Color(0xFF6B7280))),
                  Text(
                    formatMoney(_currency, _total),
                    key: const Key('plan-total'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF111827)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF111827),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text(_isEdit ? 'Save Changes' : 'Create Plan'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _currencyDropdown() {
    // A plan saved in a currency that's no longer in the list still has to
    // show up as selected.
    final options =
        supportedCurrencies.contains(_currency) ? supportedCurrencies : [...supportedCurrencies, _currency];
    return DropdownButtonFormField<String>(
      initialValue: _currency,
      isExpanded: true,
      decoration: _inputDecoration(),
      items: [for (final c in options) DropdownMenuItem(value: c, child: Text(c))],
      onChanged: (v) => setState(() => _currency = v ?? _currency),
    );
  }

  Widget _itemRow(int index) {
    final row = _rows[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: row.descCtrl,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF111827)),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Item, e.g. Flights',
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 16, color: Color(0xFF9CA3AF)),
                tooltip: 'Remove item',
                onPressed: () => _removeRow(index),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          Row(
            children: [
              const Text('Qty', style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
              const SizedBox(width: 6),
              SizedBox(
                width: 40,
                child: TextField(
                  controller: row.qtyCtrl,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
              const SizedBox(width: 12),
              const Text('Price', style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: row.priceCtrl,
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [ThousandsSeparatorInputFormatter()],
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
                  decoration: const InputDecoration(isDense: true, hintText: '0'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: _categoryDropdown(row)),
              if (row.quantity > 1 && row.price > 0)
                Text(
                  formatMoney(_currency, row.total),
                  style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _categoryDropdown(_PlanItemRow row) {
    if (_categories.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: _categories.any((c) => c.id == row.categoryId) ? row.categoryId : null,
          isDense: true,
          icon: const Icon(Icons.expand_more, size: 14, color: Color(0xFF9CA3AF)),
          style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
          items: [
            const DropdownMenuItem(value: null, child: Text('Uncategorized')),
            for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.label)),
          ],
          onChanged: (v) => setState(() => row.categoryId = v),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0xFF374151)),
      );

  InputDecoration _inputDecoration({String? hint}) => InputDecoration(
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

  Widget _textField({
    required TextEditingController controller,
    String? hint,
    int? minLines,
    int? maxLines = 1,
    TextCapitalization textCapitalization = TextCapitalization.none,
    String? Function(String?)? validator,
  }) =>
      TextFormField(
        controller: controller,
        minLines: minLines,
        maxLines: maxLines,
        textCapitalization: textCapitalization,
        validator: validator,
        style: const TextStyle(fontSize: 15, color: Color(0xFF111827)),
        decoration: _inputDecoration(hint: hint),
      );
}
