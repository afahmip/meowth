import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'api/user_api.dart';
import 'api/user_header_client.dart';
import 'config.dart';
import 'models/user.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/receipt_upload_manager.dart';
import 'services/session_manager.dart';

void main() {
  // Every http.get/post/... in the app picks its client up from this zone, so
  // all API calls are stamped with the logged-in user without each one
  // having to add the header itself.
  http.runWithClient(_start, () => UserHeaderClient(http.Client()));
}

Future<void> _start() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SessionManager.instance.load();
  unawaited(SessionManager.instance.refresh(UserApi(AppConfig.baseUrl)));
  // Registered before runApp so no status/progress update from
  // background_downloader is missed — including one delivered because the
  // OS just relaunched the app to report an upload that finished while it
  // was terminated.
  await ReceiptUploadManager.instance.init(AppConfig.baseUrl);
  runApp(const MeowtApp());
}

class MeowtApp extends StatelessWidget {
  const MeowtApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Meowth',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF111827)),
        fontFamily: 'SF Pro Display',
        useMaterial3: true,
      ),
      // Logged-out shows the login screen; once a user is picked (or was
      // already stored on this device) it goes straight to the home screen.
      home: ValueListenableBuilder<User?>(
        valueListenable: SessionManager.instance.currentUser,
        builder: (context, user, _) =>
            user == null ? const LoginScreen() : const HomeScreen(),
      ),
    );
  }
}
