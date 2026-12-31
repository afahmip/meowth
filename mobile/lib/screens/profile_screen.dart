import 'package:flutter/material.dart';
import '../api/payment_method_api.dart';
import '../api/user_api.dart';
import '../config.dart';
import '../models/payment_method.dart';
import '../models/user.dart';
import '../services/session_manager.dart';
import '../utils/currencies.dart';
import '../widgets/user_avatar.dart';
import 'categories_screen.dart';
import 'payment_methods_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final UserApi _userApi;
  late final PaymentMethodApi _paymentMethodApi;
  List<PaymentMethod> _paymentMethods = [];
  bool _loadingPaymentMethods = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _userApi = UserApi(AppConfig.baseUrl);
    _paymentMethodApi = PaymentMethodApi(AppConfig.baseUrl);
    _loadPaymentMethods();
  }

  Future<void> _loadPaymentMethods() async {
    try {
      final methods = await _paymentMethodApi.list();
      if (mounted) setState(() => _paymentMethods = methods);
    } catch (_) {
      // The payment method row just stays empty if this fails.
    } finally {
      if (mounted) setState(() => _loadingPaymentMethods = false);
    }
  }

  void _openCategories() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const CategoriesScreen()));
  }

  Future<void> _openPaymentMethods() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const PaymentMethodsScreen()));
    // Methods may have been added, renamed or deleted there, and the preferred
    // method dropdown on this page lists them.
    if (mounted) await _loadPaymentMethods();
  }

  Future<void> _logout() async {
    final navigator = Navigator.of(context);
    await SessionManager.instance.logout();
    // The app root swaps to the login screen on its own once the session is
    // cleared, but routes pushed on top of it (this one) would stay put.
    navigator.popUntil((route) => route.isFirst);
  }

  // Saves both preferences together: the server replaces them as a whole, so
  // whichever one wasn't just changed is passed through as it already was.
  Future<void> _savePreferences({
    required String? currency,
    required int? paymentMethodId,
  }) async {
    setState(() => _saving = true);
    try {
      final updated = await _userApi.updatePreferences(
        currency: currency,
        paymentMethodId: paymentMethodId,
      );
      await SessionManager.instance.updateUser(updated);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save preferences')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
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
          'Profile',
          style: TextStyle(
            color: Color(0xFF111827),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        iconTheme: const IconThemeData(color: Color(0xFF111827)),
      ),
      body: ValueListenableBuilder<User?>(
        valueListenable: SessionManager.instance.currentUser,
        builder: (context, user, _) {
          if (user == null) return const SizedBox.shrink();
          return ListView(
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
                    UserAvatar(name: user.name, radius: 36),
                    const SizedBox(height: 16),
                    Text(
                      user.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF111827),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _sectionTitle('Preferences'),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    _preferenceRow('Currency', _currencyDropdown(user)),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    _preferenceRow('Payment Method', _paymentMethodDropdown(user)),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  'Used as the starting values when you add a transaction.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                ),
              ),
              const SizedBox(height: 12),
              _sectionTitle('Settings'),
              const SizedBox(height: 8),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    _linkRow(Icons.sell_outlined, 'Categories', _openCategories),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    _linkRow(Icons.credit_card_outlined, 'Payment Methods', _openPaymentMethods),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _logout,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Icon(Icons.logout, size: 20, color: Color(0xFFDC2626)),
                        SizedBox(width: 12),
                        Text(
                          'Log out',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _currencyDropdown(User user) {
    final current = user.preferredCurrency ?? defaultCurrency;
    // Keeps a stored currency outside the supported list selectable instead
    // of tripping the dropdown's "value must be one of the items" assertion.
    final options = supportedCurrencies.contains(current)
        ? supportedCurrencies
        : [...supportedCurrencies, current];
    return DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: current,
        items: [
          for (final c in options) DropdownMenuItem(value: c, child: Text(c)),
        ],
        onChanged: _saving
            ? null
            : (v) => _savePreferences(
                  currency: v,
                  paymentMethodId: user.preferredPaymentMethodId,
                ),
        style: _valueStyle,
      ),
    );
  }

  Widget _paymentMethodDropdown(User user) {
    if (_loadingPaymentMethods) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    // A preferred method that no longer shows up in the list (deleted since)
    // reads as "None", same as the transaction form's dropdown.
    final selected = _paymentMethods.any((m) => m.id == user.preferredPaymentMethodId)
        ? user.preferredPaymentMethodId
        : null;
    return DropdownButtonHideUnderline(
      child: DropdownButton<int?>(
        value: selected,
        items: [
          const DropdownMenuItem(value: null, child: Text('None')),
          for (final m in _paymentMethods)
            DropdownMenuItem(value: m.id, child: Text(m.label)),
        ],
        onChanged: _saving
            ? null
            : (v) => _savePreferences(
                  currency: user.preferredCurrency,
                  paymentMethodId: v,
                ),
        style: _valueStyle,
      ),
    );
  }

  static const _valueStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: Color(0xFF111827),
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

  Widget _linkRow(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF111827)),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: _valueStyle)),
              const Icon(Icons.chevron_right, size: 20, color: Color(0xFF9CA3AF)),
            ],
          ),
        ),
      );

  Widget _preferenceRow(String label, Widget control) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
            ),
            Flexible(
              child: Align(alignment: Alignment.centerRight, child: control),
            ),
          ],
        ),
      );
}
