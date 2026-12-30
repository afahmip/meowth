import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import '../api/category_api.dart';
import '../api/payment_method_api.dart';
import '../api/receipt_api.dart';
import '../api/transaction_api.dart';
import '../config.dart';
import '../models/category.dart';
import '../models/payment_method.dart';
import '../models/receipt.dart';
import '../models/transaction.dart';
import '../services/session_manager.dart';
import '../utils/drive_image.dart';
import '../utils/number_format.dart';
import '../utils/receipt_file.dart';
import '../widgets/other_amounts_editor.dart';
import '../widgets/pdf_receipt.dart';
import '../widgets/receipt_items_sheet.dart';

// A row in the items editor. `id` is null for a row the user just added
// that doesn't exist on the server yet, which is how submit tells "add"
// apart from "update" for each row.
class _FormItem {
  final int? id;
  final TextEditingController descCtrl;
  final TextEditingController amountCtrl;
  final TextEditingController qtyCtrl;
  int? categoryId;

  _FormItem({
    this.id,
    String description = '',
    double amount = 0,
    int quantity = 1,
    this.categoryId,
  })  : descCtrl = TextEditingController(text: description),
        amountCtrl = TextEditingController(
            text: amount == 0 ? '' : formatAmountForInput(amount, alwaysShowDecimals: true)),
        qtyCtrl = TextEditingController(text: quantity.toString());

  void dispose() {
    descCtrl.dispose();
    amountCtrl.dispose();
    qtyCtrl.dispose();
  }
}

class TransactionFormScreen extends StatefulWidget {
  final TransactionApi api;
  final Transaction? transaction;

  const TransactionFormScreen({super.key, required this.api, this.transaction});

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final CategoryApi _categoryApi;
  late final PaymentMethodApi _paymentMethodApi;
  late final ReceiptApi _receiptApi;
  final _picker = ImagePicker();
  File? _pickedReceiptImage;
  bool _uploadingReceipt = false;
  // Whether attaching a receipt also has the server read it, to offer to fill
  // in this transaction's items from it.
  bool _readItems = true;
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _amountCtrl;
  late String _currency;
  late List<TransactionAmount> _otherAmounts;
  // Bumped to rebuild the currency rows when they're changed from outside the
  // editor, which only reads its initial value once.
  int _otherAmountsRevision = 0;
  late String _type;
  late String _spendingType;
  late int _importanceLevel;
  int? _categoryId;
  int? _paymentMethodId;
  List<Category> _categories = [];
  List<PaymentMethod> _paymentMethods = [];
  DateTime? _date;
  late List<_FormItem> _items;
  final List<int> _removedItemIds = [];
  bool _loading = false;

  bool get _isEdit => widget.transaction != null;

  @override
  void initState() {
    super.initState();
    final t = widget.transaction;
    _categoryApi = CategoryApi(AppConfig.baseUrl);
    _categoryApi.list().then((cats) {
      if (mounted) setState(() => _categories = cats);
    }).catchError((_) {});
    _paymentMethodApi = PaymentMethodApi(AppConfig.baseUrl);
    _paymentMethodApi.list().then((methods) {
      if (!mounted) return;
      setState(() {
        _paymentMethods = methods;
        // A new transaction starts out with the user's preferred payment
        // method (when it still exists). An existing one keeps its own,
        // including none.
        final preferred = SessionManager.instance.preferredPaymentMethodId;
        if (!_isEdit && preferred != null && methods.any((m) => m.id == preferred)) {
          _paymentMethodId = preferred;
        }
      });
    }).catchError((_) {});
    _receiptApi = ReceiptApi(AppConfig.baseUrl);
    _merchantCtrl = TextEditingController(text: t?.merchant ?? '');
    _amountCtrl = TextEditingController(
        text: t != null ? formatAmountForInput(t.amount) : '');
    _currency = (t?.currency ?? SessionManager.instance.preferredCurrency).toUpperCase();
    _otherAmounts = List.of(t?.otherAmounts ?? const []);
    _type = t?.type ?? 'expense';
    _spendingType = t?.spendingType ?? 'one_time';
    _importanceLevel = t?.importanceLevel ?? 3;
    _categoryId = t?.categoryId;
    _paymentMethodId = t?.paymentMethodId;
    if (t?.transactionDate != null) {
      _date = DateTime.tryParse(t!.transactionDate!);
    }
    _items = (t?.items ?? [])
        .map((i) => _FormItem(
              id: i.id,
              description: i.description,
              amount: i.amount,
              quantity: i.quantity,
              categoryId: i.categoryId,
            ))
        .toList();
  }

  @override
  void dispose() {
    _merchantCtrl.dispose();
    _amountCtrl.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  void _addItem() {
    setState(() => _items.add(_FormItem()));
  }

  void _removeItem(int index) {
    final item = _items[index];
    if (item.id != null) _removedItemIds.add(item.id!);
    setState(() {
      _items.removeAt(index);
    });
    item.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      // Rows left blank (no description typed) are dropped rather than
      // submitted as junk items.
      final liveItems = _items.where((i) => i.descCtrl.text.trim().isNotEmpty).toList();

      if (_isEdit) {
        final txnId = widget.transaction!.id;
        await widget.api.update(
          txnId,
          TransactionInput(
            merchant: _merchantCtrl.text.trim(),
            amount: parseAmount(_amountCtrl.text.trim())!,
            currency: _currency,
            otherAmounts: _otherAmounts,
            type: _type,
            spendingType: _spendingType,
            importanceLevel: _importanceLevel,
            transactionDate: _date?.toIso8601String().substring(0, 10),
            categoryId: _categoryId,
            paymentMethodId: _paymentMethodId,
          ),
        );

        for (final id in _removedItemIds) {
          await widget.api.deleteItem(txnId, id);
        }

        final newItems = <TransactionItemInput>[];
        for (final item in liveItems) {
          final input = TransactionItemInput(
            description: item.descCtrl.text.trim(),
            amount: parseAmount(item.amountCtrl.text.trim()) ?? 0,
            quantity: int.tryParse(item.qtyCtrl.text.trim()) ?? 1,
            categoryId: item.categoryId,
          );
          if (item.id != null) {
            await widget.api.updateItem(txnId, item.id!, input);
          } else {
            newItems.add(input);
          }
        }
        await widget.api.addItems(txnId, newItems);
      } else {
        await widget.api.create(TransactionInput(
          merchant: _merchantCtrl.text.trim(),
          amount: parseAmount(_amountCtrl.text.trim())!,
          currency: _currency,
          otherAmounts: _otherAmounts,
          type: _type,
          spendingType: _spendingType,
          importanceLevel: _importanceLevel,
          transactionDate: _date?.toIso8601String().substring(0, 10),
          categoryId: _categoryId,
          paymentMethodId: _paymentMethodId,
          items: liveItems
              .map((item) => TransactionItemInput(
                    description: item.descCtrl.text.trim(),
                    amount: parseAmount(item.amountCtrl.text.trim()) ?? 0,
                    quantity: int.tryParse(item.qtyCtrl.text.trim()) ?? 1,
                    categoryId: item.categoryId,
                  ))
              .toList(),
        ));
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickAndUploadReceipt(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return;
    await _uploadReceiptFile(File(picked.path));
  }

  Future<void> _pickAndUploadPdf() async {
    File? file;
    try {
      file = await pickPdfFile();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick a PDF: $e')),
        );
      }
      return;
    }
    if (file == null) return;
    await _uploadReceiptFile(file);
  }

  Future<void> _uploadReceiptFile(File file) async {
    setState(() {
      _pickedReceiptImage = file;
      _uploadingReceipt = true;
    });
    final analyze = _readItems;
    ReceiptAnalysis? analysis;
    try {
      analysis = await _receiptApi.uploadReceipt(widget.transaction!.id, file, analyze: analyze);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingReceipt = false);
    }
    if (analysis != null && analyze && mounted) await _reviewAnalysis(analysis);
  }

  // The receipt is attached by now; this is about its other currencies and its
  // items. Anything that stops the analysis from yielding items says so rather
  // than failing silently, and the user is only asked to choose when there's
  // something to choose.
  Future<void> _reviewAnalysis(ReceiptAnalysis analysis) async {
    final messenger = ScaffoldMessenger.of(context);
    if (analysis.error != null) {
      messenger.showSnackBar(SnackBar(
        content: Text("Receipt attached, but its items couldn't be read: ${analysis.error}"),
      ));
      return;
    }
    final addedAmounts = await _offerOtherAmounts(analysis);
    if (!mounted) return;
    final candidates = analysis.transactions.where((t) => t.items.isNotEmpty).toList();
    if (candidates.isEmpty) {
      messenger.showSnackBar(SnackBar(
        content: Text(addedAmounts
            ? 'Currency amounts added — save to keep the changes.'
            : 'Receipt attached. No line items were found on it.'),
      ));
      return;
    }

    final choice = await showReceiptItemsSheet(
      context,
      candidates: candidates,
      transactionAmount: parseAmount(_amountCtrl.text) ?? widget.transaction!.amount,
      transactionCurrency: _currency,
      hasExistingItems: _items.any((i) => i.descCtrl.text.trim().isNotEmpty),
    );
    if (choice == null || !mounted) return;

    _applyReceiptItems(choice);
    messenger.showSnackBar(const SnackBar(
      content: Text('Items updated from the receipt — save to keep the changes.'),
    ));
  }

  // Offers the totals the receipt shows in other currencies and isn't already
  // recorded here. Like the items, they're only staged until the user saves.
  Future<bool> _offerOtherAmounts(ReceiptAnalysis analysis) async {
    final found = receiptOtherAmounts(
      analysis.transactions,
      amount: parseAmount(_amountCtrl.text) ?? widget.transaction!.amount,
      currency: _currency,
    )
        .where((a) => !_otherAmounts
            .any((o) => o.currency == a.currency && o.amount == a.amount))
        .toList();
    if (found.isEmpty) return false;

    final add = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Other currencies on the receipt'),
        content: Text(found
            .map((a) => '${a.currency} ${formatAmountForInput(a.amount)}')
            .join('\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add amounts'),
          ),
        ],
      ),
    );
    if (add != true || !mounted) return false;

    // A currency already listed is updated to what the receipt says.
    setState(() {
      _otherAmounts = cleanOtherAmounts([...found, ..._otherAmounts], _currency);
      _otherAmountsRevision++;
    });
    return true;
  }

  // Stages the receipt's items in the form like any other edit — nothing is
  // written until the user saves, so they can still tweak or back out.
  // Replacing marks the existing rows for deletion on save.
  void _applyReceiptItems(ReceiptItemsChoice choice) {
    final replaced = <_FormItem>[];
    setState(() {
      if (choice.replace) {
        for (final item in _items) {
          if (item.id != null) _removedItemIds.add(item.id!);
        }
        replaced.addAll(_items);
        _items.clear();
      }
      for (final d in choice.items) {
        _items.add(_FormItem(
          description: d.description,
          amount: d.amount,
          quantity: d.quantity,
          categoryId: d.categoryId,
        ));
      }
    });
    for (final item in replaced) {
      item.dispose();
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
          _isEdit ? 'Edit Transaction' : 'New Transaction',
          style: const TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        iconTheme: const IconThemeData(color: Color(0xFF111827)),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _label('Type'),
            const SizedBox(height: 8),
            _typeSelector(),
            const SizedBox(height: 16),
            _label('Spending Type'),
            const SizedBox(height: 8),
            _spendingTypeSelector(),
            const SizedBox(height: 16),
            _label('Merchant / Description'),
            const SizedBox(height: 8),
            _textField(
              controller: _merchantCtrl,
              hint: 'e.g. Starbucks',
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label('Amount'),
                      const SizedBox(height: 8),
                      _textField(
                        controller: _amountCtrl,
                        hint: '0',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [ThousandsSeparatorInputFormatter()],
                        validator: (v) {
                          if (v == null || v.isEmpty) return 'Required';
                          if (parseAmount(v) == null) return 'Invalid';
                          return null;
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label('Currency'),
                      const SizedBox(height: 8),
                      _currencyDropdown(),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OtherAmountsEditor(
              key: ValueKey(_otherAmountsRevision),
              initial: _otherAmounts,
              primaryCurrency: _currency,
              onChanged: (amounts) => _otherAmounts = amounts,
            ),
            const SizedBox(height: 16),
            _label('Date'),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _pickDate,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined,
                        size: 16, color: Color(0xFF6B7280)),
                    const SizedBox(width: 8),
                    Text(
                      _date != null
                          ? _date!.toIso8601String().substring(0, 10)
                          : 'Select date',
                      style: TextStyle(
                        color: _date != null
                            ? const Color(0xFF111827)
                            : const Color(0xFF9CA3AF),
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _label('Category'),
            const SizedBox(height: 8),
            _categoryDropdown(),
            const SizedBox(height: 16),
            _label('Payment Method'),
            const SizedBox(height: 8),
            _paymentMethodDropdown(),
            const SizedBox(height: 16),
            _label('Importance'),
            const SizedBox(height: 8),
            _importanceSelector(),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _label('Items'),
                TextButton.icon(
                  onPressed: _addItem,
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
            for (var i = 0; i < _items.length; i++) _itemRow(i),
            if (_isEdit) ...[
              const SizedBox(height: 24),
              _label('Receipt'),
              const SizedBox(height: 8),
              _receiptSection(),
            ],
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
          child: SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _loading ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF111827),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: 0,
              ),
              child: _loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : Text(_isEdit ? 'Save Changes' : 'Create Transaction'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _receiptSection() {
    final networkUrl = widget.transaction?.receiptImageUrl;
    final networkSrc = networkUrl != null ? driveImageSrc(networkUrl) : null;
    final picked = _pickedReceiptImage;
    final pickedIsPdf = picked != null && isPdfName(picked.path);
    final networkIsPdf =
        picked == null && networkUrl != null && widget.transaction!.receiptIsPdf;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pickedIsPdf || networkIsPdf) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              children: [
                PdfReceiptBanner(
                  label: pickedIsPdf ? p.basename(picked.path) : null,
                  onTap: networkIsPdf ? () => openReceiptUrl(context, networkUrl) : null,
                ),
                if (_uploadingReceipt) _uploadingOverlay(),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ] else if (picked != null || networkSrc != null) ...[
          GestureDetector(
            onTap: () => showDialog(
              context: context,
              builder: (_) => Dialog(
                backgroundColor: Colors.black,
                insetPadding: const EdgeInsets.all(12),
                child: InteractiveViewer(
                  child: _pickedReceiptImage != null
                      ? Image.file(_pickedReceiptImage!)
                      : Image.network(networkSrc!,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  _pickedReceiptImage != null
                      ? Image.file(
                          _pickedReceiptImage!,
                          height: 160,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        )
                      : Image.network(
                          networkSrc!,
                          height: 160,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                  if (_uploadingReceipt) _uploadingOverlay(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeThumbColor: Colors.white,
          activeTrackColor: const Color(0xFF111827),
          title: const Text('Read items from the receipt',
              style: TextStyle(fontSize: 14, color: Color(0xFF111827))),
          subtitle: const Text(
            'Offers to fill in items and other currencies from the receipt',
            style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
          ),
          value: _readItems,
          onChanged: _uploadingReceipt ? null : (v) => setState(() => _readItems = v),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _uploadingReceipt
                    ? null
                    : () => _pickAndUploadReceipt(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                label: const Text('Take Photo'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF111827),
                  side: const BorderSide(color: Color(0xFFE5E7EB)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _uploadingReceipt
                    ? null
                    : () => _pickAndUploadReceipt(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Gallery'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF111827),
                  side: const BorderSide(color: Color(0xFFE5E7EB)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _uploadingReceipt ? null : _pickAndUploadPdf,
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Attach PDF'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF111827),
              side: const BorderSide(color: Color(0xFFE5E7EB)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ],
    );
  }

  Widget _uploadingOverlay() => Positioned.fill(
        child: Container(
          color: Colors.black38,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                if (_readItems) ...[
                  const SizedBox(height: 8),
                  const Text('Reading receipt…',
                      style: TextStyle(fontSize: 12, color: Colors.white)),
                ],
              ],
            ),
          ),
        ),
      );

  Widget _categoryDropdown() {
    // Guards against passing a value DropdownButtonFormField doesn't have a
    // matching item for yet, e.g. right after opening the edit form, before
    // the category list has finished loading.
    final value = _categories.any((c) => c.id == _categoryId) ? _categoryId : null;
    return DropdownButtonFormField<int?>(
      value: value,
      isExpanded: true,
      items: [
        const DropdownMenuItem(value: null, child: Text('Uncategorized')),
        for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.label)),
      ],
      onChanged: (v) => setState(() => _categoryId = v),
      decoration: _fieldDecoration(),
    );
  }

  static const _currencyOptions = ['AED', 'IDR'];

  Widget _currencyDropdown() {
    // Keeps whatever currency an existing transaction already has as a
    // selectable option even if it's outside the usual AED/IDR pair (e.g.
    // one saved from a scanned receipt in another currency) — otherwise
    // saving the form without touching this field would silently coerce it
    // to the dropdown's default instead of preserving it.
    final options = _currencyOptions.contains(_currency)
        ? _currencyOptions
        : [..._currencyOptions, _currency];
    return DropdownButtonFormField<String>(
      value: _currency,
      isExpanded: true,
      items: [
        for (final c in options) DropdownMenuItem(value: c, child: Text(c)),
      ],
      onChanged: (v) => setState(() => _currency = v!),
      decoration: _fieldDecoration(),
    );
  }

  Widget _paymentMethodDropdown() {
    // Same not-yet-loaded guard as _categoryDropdown().
    final value =
        _paymentMethods.any((m) => m.id == _paymentMethodId) ? _paymentMethodId : null;
    return DropdownButtonFormField<int?>(
      value: value,
      isExpanded: true,
      items: [
        const DropdownMenuItem(value: null, child: Text('None')),
        for (final m in _paymentMethods) DropdownMenuItem(value: m.id, child: Text(m.label)),
      ],
      onChanged: (v) => setState(() => _paymentMethodId = v),
      decoration: _fieldDecoration(),
    );
  }

  InputDecoration _fieldDecoration() => InputDecoration(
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

  Widget _itemRow(int index) {
    final item = _items[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: item.descCtrl,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF111827)),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Item description',
                  ),
                ),
                if (_categories.isNotEmpty)
                  DropdownButtonHideUnderline(
                    child: DropdownButton<int?>(
                      value: _categories.any((c) => c.id == item.categoryId) ? item.categoryId : null,
                      isDense: true,
                      icon: const Icon(Icons.expand_more, size: 14, color: Color(0xFF9CA3AF)),
                      style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Uncategorized')),
                        for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.label)),
                      ],
                      onChanged: (v) => setState(() => item.categoryId = v),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 32,
            child: TextField(
              controller: item.qtyCtrl,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
              decoration: const InputDecoration(isDense: true, border: InputBorder.none),
            ),
          ),
          const Text('×', style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
          SizedBox(
            width: 64,
            child: TextField(
              controller: item.amountCtrl,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [ThousandsSeparatorInputFormatter()],
              style: const TextStyle(fontSize: 13, color: Color(0xFF374151)),
              decoration: const InputDecoration(isDense: true, border: InputBorder.none),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16, color: Color(0xFF9CA3AF)),
            onPressed: () => _removeItem(index),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            visualDensity: VisualDensity.compact,
          ),
        ],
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

  Widget _textField({
    required TextEditingController controller,
    String? hint,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) =>
      TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        validator: validator,
        style: const TextStyle(fontSize: 15, color: Color(0xFF111827)),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF9CA3AF)),
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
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
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFFDC2626)),
          ),
        ),
      );

  Widget _spendingTypeSelector() => Row(
        children: [
          for (final entry in const {
            'one_time': 'One-time',
            'living_cost': 'Living Cost',
          }.entries)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _spendingType = entry.key),
                child: Container(
                  margin: EdgeInsets.only(
                      right: entry.key != 'living_cost' ? 8 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: _spendingType == entry.key
                        ? const Color(0xFF111827)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _spendingType == entry.key
                          ? const Color(0xFF111827)
                          : const Color(0xFFE5E7EB),
                    ),
                  ),
                  child: Text(
                    entry.value,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: _spendingType == entry.key
                          ? Colors.white
                          : const Color(0xFF374151),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _importanceSelector() => Row(
        children: [
          for (var level = 1; level <= 5; level++)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _importanceLevel = level),
                child: Container(
                  margin: EdgeInsets.only(right: level != 5 ? 8 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: _importanceLevel == level
                        ? const Color(0xFF111827)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _importanceLevel == level
                          ? const Color(0xFF111827)
                          : const Color(0xFFE5E7EB),
                    ),
                  ),
                  child: Text(
                    '$level',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: _importanceLevel == level
                          ? Colors.white
                          : const Color(0xFF374151),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _typeSelector() => Row(
        children: [
          for (final type in ['expense', 'income', 'transfer'])
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _type = type),
                child: Container(
                  margin: EdgeInsets.only(
                      right: type != 'transfer' ? 8 : 0),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: _type == type
                        ? const Color(0xFF111827)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _type == type
                          ? const Color(0xFF111827)
                          : const Color(0xFFE5E7EB),
                    ),
                  ),
                  child: Text(
                    type[0].toUpperCase() + type.substring(1),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: _type == type
                          ? Colors.white
                          : const Color(0xFF374151),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
}
