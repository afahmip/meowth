import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api/user_api.dart';
import '../models/user.dart';
import '../utils/currencies.dart';

// Who is using the app on this device. There's no password or token — the
// login screen just lets someone pick one of the backend's users — so the
// choice is kept in shared_preferences and sent with every request as the
// X-User-ID header (see UserHeaderClient). ValueNotifier lets the app root
// swap between the login screen and the home screen as it changes.
//
// The user's preferences (see ProfileScreen) live on the server; a copy is
// kept here too so forms can read them instantly, without a round trip.
class SessionManager {
  SessionManager._();
  static final SessionManager instance = SessionManager._();

  static const _idKey = 'session_user_id';
  static const _nameKey = 'session_user_name';
  static const _currencyKey = 'session_preferred_currency';
  static const _paymentMethodKey = 'session_preferred_payment_method_id';

  final ValueNotifier<User?> currentUser = ValueNotifier(null);

  // Currency a new transaction starts out with.
  String get preferredCurrency =>
      currentUser.value?.preferredCurrency ?? defaultCurrency;

  int? get preferredPaymentMethodId => currentUser.value?.preferredPaymentMethodId;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(_idKey);
    final name = prefs.getString(_nameKey);
    if (id != null && name != null) {
      currentUser.value = User(
        id: id,
        name: name,
        preferredCurrency: prefs.getString(_currencyKey),
        preferredPaymentMethodId: prefs.getInt(_paymentMethodKey),
      );
    }
  }

  Future<void> login(User user) => updateUser(user);

  // Replaces the logged-in user (e.g. after their preferences changed),
  // keeping the stored copy in step.
  Future<void> updateUser(User user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_idKey, user.id);
    await prefs.setString(_nameKey, user.name);
    if (user.preferredCurrency != null) {
      await prefs.setString(_currencyKey, user.preferredCurrency!);
    } else {
      await prefs.remove(_currencyKey);
    }
    if (user.preferredPaymentMethodId != null) {
      await prefs.setInt(_paymentMethodKey, user.preferredPaymentMethodId!);
    } else {
      await prefs.remove(_paymentMethodKey);
    }
    currentUser.value = user;
  }

  // Re-reads the logged-in user from the server, since their preferences may
  // have been changed from another device since this one last saw them.
  // Offline (or any failure) just keeps the stored copy.
  Future<void> refresh(UserApi api) async {
    final current = currentUser.value;
    if (current == null) return;
    try {
      final user = await api.me();
      // Skip if someone else logged in while the request was in flight.
      if (currentUser.value?.id == user.id) await updateUser(user);
    } catch (_) {}
  }

  Future<void> logout() async {
    currentUser.value = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_idKey);
    await prefs.remove(_nameKey);
    await prefs.remove(_currencyKey);
    await prefs.remove(_paymentMethodKey);
  }
}
