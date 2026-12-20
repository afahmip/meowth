import 'package:http/http.dart' as http;
import '../services/session_manager.dart';

const userIdHeader = 'X-User-ID';

// Stamps every request with the logged-in user so the backend can record who
// created each transaction/receipt. Installed once in main() through
// http.runWithClient, which is what lets the plain top-level http.get/post
// calls across the API classes pick it up without each one adding the header.
class UserHeaderClient extends http.BaseClient {
  final http.Client _inner;

  UserHeaderClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final session = SessionManager.instance;
    final user = session.currentUser.value;
    if (user != null) request.headers[userIdHeader] = '${user.id}';

    final response = await _inner.send(request);

    // The server rejects an id it doesn't know (e.g. its database was
    // reset). Drop that stale login so the login screen comes back, instead
    // of leaving the app stuck with every request failing. Only if it's
    // still the same login — a user who has since switched must not be
    // kicked out by a response to the previous user's request.
    if (user != null &&
        response.statusCode == 401 &&
        identical(session.currentUser.value, user)) {
      await session.logout();
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
