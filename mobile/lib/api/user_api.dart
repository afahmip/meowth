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
}
