import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/user.dart';

class UserApi {
  final String baseUrl;

  const UserApi(this.baseUrl);

  Future<List<User>> list() async {
    final res = await http.get(Uri.parse('$baseUrl/users'));
    if (res.statusCode != 200) throw Exception('Failed to load users');
    final List data = jsonDecode(res.body);
    return data.map((e) => User.fromJson(e)).toList();
  }

  // The logged-in user (identified by the X-User-ID header), with their
  // current preferences.
  Future<User> me() async {
    final res = await http.get(Uri.parse('$baseUrl/users/me'));
    if (res.statusCode != 200) throw Exception('Failed to load profile');
    return User.fromJson(jsonDecode(res.body));
  }

  // Replaces both preferences at once — a null clears that preference.
  Future<User> updatePreferences({String? currency, int? paymentMethodId}) async {
    final res = await http.put(
      Uri.parse('$baseUrl/users/me/preferences'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'preferred_currency': currency,
        'preferred_payment_method_id': paymentMethodId,
      }),
    );
    if (res.statusCode != 200) {
      throw Exception(res.body.isNotEmpty ? res.body.trim() : 'Failed to save preferences');
    }
    return User.fromJson(jsonDecode(res.body));
  }
}
