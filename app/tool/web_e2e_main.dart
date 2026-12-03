import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_errors.dart';
import 'package:trip_planner_app/core/supabase/supabase_config.dart';
import 'package:trip_planner_app/main.dart' show runTripPlanner;

// Never compiled by the production build. The browser signs in to disposable
// Auth through the real Dart client, without using Google or changing its UI.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final url = Uri.parse(const String.fromEnvironment('SUPABASE_URL'));
  const email = String.fromEnvironment('TRIP_E2E_EMAIL');
  const password = String.fromEnvironment('TRIP_E2E_PASSWORD');
  if (url.scheme != 'http' ||
      url.host != '127.0.0.1' ||
      !url.hasPort ||
      !email.endsWith('@example.test') ||
      password.isEmpty) {
    throw StateError('Web E2E only accepts a disposable loopback account.');
  }

  DiagnosticErrors.install();
  final semantics = SemanticsBinding.instance.ensureSemantics();
  // Keep the handle alive for this browser document, including after login.
  WidgetsBinding.instance.addObserver(_SemanticsLifetime(semantics));
  await AppSupabaseConfig.initialize();
  final auth = Supabase.instance.client.auth;
  if (auth.currentSession != null) {
    await runTripPlanner();
    return;
  }

  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () async {
              await auth.signInWithPassword(email: email, password: password);
              await runTripPlanner();
            },
            child: const Text('Sign in to local test account'),
          ),
        ),
      ),
    ),
  );
}

class _SemanticsLifetime with WidgetsBindingObserver {
  _SemanticsLifetime(this.handle);

  final SemanticsHandle handle;
}
