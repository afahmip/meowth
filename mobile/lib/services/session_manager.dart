import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';

// Who is using the app on this device. There's no password or token — the
// login screen just lets someone pick one of the backend's users — so the
// choice is kept in shared_preferences and sent with every request as the
// X-User-ID header (see UserHeaderClient). ValueNotifier lets the app root
// swap between the login screen and the home screen as it changes.
class SessionManager {
  SessionManager._();
  static final SessionManager instance = SessionManager._();

  static const _idKey = 'session_user_id';
  static const _nameKey = 'session_user_name';

  final ValueNotifier<User?> currentUser = ValueNotifier(null);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(_idKey);
    final name = prefs.getString(_nameKey);
    if (id != null && name != null) {
      currentUser.value = User(id: id, name: name);
    }
  }

  Future<void> login(User user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_idKey, user.id);
    await prefs.setString(_nameKey, user.name);
    currentUser.value = user;
  }

  Future<void> logout() async {
    currentUser.value = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_idKey);
    await prefs.remove(_nameKey);
  }
}
