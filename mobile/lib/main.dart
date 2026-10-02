import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'core/crypto_service.dart';
import 'core/secure_store.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'state/app_state.dart';
import 'theme.dart';

/// Base URL of the FastAPI backend. For Android emulator use 10.0.2.2.
const String kBaseUrl = String.fromEnvironment(
  'TIJORI_API',
  defaultValue: 'http://10.0.2.2:8000',
);

void main() {
  runApp(const TijoriApp());
}

class TijoriApp extends StatelessWidget {
  const TijoriApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState(
        api: ApiClient(baseUrl: kBaseUrl),
        crypto: CryptoService(),
        store: SecureStore(),
      ),
      child: MaterialApp(
        title: 'Tijori.ai',
        debugShowCheckedModeBanner: false,
        theme: TijoriTheme.build(),
        home: const _Root(),
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return state.authenticated ? const HomeShell() : const LoginScreen();
  }
}
