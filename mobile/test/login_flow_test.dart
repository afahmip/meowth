import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/user_header_client.dart';
import 'package:meowth/main.dart';
import 'package:meowth/services/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Client _fakeServer(List<String?> userHeaders) => UserHeaderClient(
      MockClient((req) async {
        userHeaders.add(req.headers[userIdHeader]);
        switch (req.url.path) {
          case '/users':
            return http.Response(
              '[{"id":1,"name":"Fahmi"},{"id":2,"name":"Salsa"}]',
              200,
            );
          case '/transactions':
            return http.Response('{"items":[],"has_more":false}', 200);
          default:
            return http.Response('[]', 200);
        }
      }),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionManager.instance.currentUser.value = null;
  });

  testWidgets('login → home → profile → log out', (tester) async {
    final userHeaders = <String?>[];

    await http.runWithClient(() async {
      await tester.pumpWidget(const MeowtApp());
      await tester.pumpAndSettle();

      // Logged out: the login screen offers both users.
      expect(find.text('Who is using the app?'), findsOneWidget);
      expect(find.text('Fahmi'), findsOneWidget);
      expect(find.text('Salsa'), findsOneWidget);

      await tester.tap(find.text('Salsa'));
      await tester.pumpAndSettle();

      // Home loaded its data as Salsa.
      expect(find.text('Transactions'), findsOneWidget);
      expect(userHeaders.whereType<String>().toSet(), {'2'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('session_user_id'), 2);

      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Salsa'), findsOneWidget);

      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();

      // Back on the login screen, with the stored login cleared.
      expect(find.text('Who is using the app?'), findsOneWidget);
      expect(prefs.getInt('session_user_id'), isNull);
    }, () => _fakeServer(userHeaders));
  });

  testWidgets('an already stored login skips the login screen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'session_user_id': 1,
      'session_user_name': 'Fahmi',
    });
    await SessionManager.instance.load();

    await http.runWithClient(() async {
      await tester.pumpWidget(const MeowtApp());
      await tester.pumpAndSettle();

      expect(find.text('Who is using the app?'), findsNothing);
      expect(find.text('Transactions'), findsOneWidget);
    }, () => _fakeServer([]));
  });
}
