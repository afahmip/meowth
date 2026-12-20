import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/user_header_client.dart';
import 'package:meowth/models/user.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const fahmi = User(id: 1, name: 'Fahmi');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  test('sends the logged-in user id, including via top-level http calls', () async {
    await SessionManager.instance.login(fahmi);
    final seen = <String?>[];
    final inner = MockClient((req) async {
      seen.add(req.headers[userIdHeader]);
      return http.Response('ok', 200);
    });

    await UserHeaderClient(inner).get(Uri.parse('http://x/transactions'));
    await http.runWithClient(
      () => http.get(Uri.parse('http://x/transactions')),
      () => UserHeaderClient(inner),
    );

    expect(seen, ['1', '1']);
  });

  test('sends no header while logged out', () async {
    String? seen = 'unset';
    final inner = MockClient((req) async {
      seen = req.headers[userIdHeader];
      return http.Response('ok', 200);
    });

    await UserHeaderClient(inner).get(Uri.parse('http://x/users'));

    expect(seen, isNull);
  });

  test('a 401 drops the stale login', () async {
    await SessionManager.instance.login(fahmi);
    final inner = MockClient((req) async => http.Response('unknown user', 401));

    await UserHeaderClient(inner).get(Uri.parse('http://x/transactions'));

    expect(SessionManager.instance.currentUser.value, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('session_user_id'), isNull);
  });

  test('session survives a restart', () async {
    await SessionManager.instance.login(fahmi);
    SessionManager.instance.currentUser.value = null;

    await SessionManager.instance.load();

    expect(SessionManager.instance.currentUser.value?.id, 1);
    expect(SessionManager.instance.currentUser.value?.name, 'Fahmi');
  });
}
