import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_errors.dart';
import 'package:trip_planner_app/features/auth/data/auth_service.dart';
import 'package:trip_planner_app/core/supabase/supabase_config.dart';
import 'package:trip_planner_app/main.dart' show runTripPlanner;

// Never compiled by the production build. The browser signs in to disposable
// Auth through the real Dart client while using the production screen and router.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final url = Uri.parse(const String.fromEnvironment('SUPABASE_URL'));
  final inviteBase = Uri.parse(const String.fromEnvironment('INVITE_BASE_URL'));
  const ownerEmail = String.fromEnvironment('TRIP_E2E_OWNER_EMAIL');
  const ownerPassword = String.fromEnvironment('TRIP_E2E_OWNER_PASSWORD');
  const inviteeEmail = String.fromEnvironment('TRIP_E2E_INVITEE_EMAIL');
  const inviteePassword = String.fromEnvironment('TRIP_E2E_INVITEE_PASSWORD');
  if (url.scheme != 'http' ||
      url.host != '127.0.0.1' ||
      !url.hasPort ||
      inviteBase.scheme != 'http' ||
      inviteBase.host != 'localhost' ||
      !inviteBase.hasPort ||
      inviteBase.origin != Uri.base.origin ||
      !ownerEmail.endsWith('@example.test') ||
      !inviteeEmail.endsWith('@example.test') ||
      ownerEmail == inviteeEmail ||
      ownerPassword.isEmpty ||
      inviteePassword.isEmpty) {
    throw StateError('Web E2E only accepts a disposable loopback account.');
  }

  DiagnosticErrors.install();
  final semantics = SemanticsBinding.instance.ensureSemantics();
  // Keep the handle alive for this browser document, including after login.
  WidgetsBinding.instance.addObserver(_SemanticsLifetime(semantics));
  await AppSupabaseConfig.initialize();
  final role = Uri.base.queryParameters['e2e-role'] ?? 'owner';
  if (role != 'owner' && role != 'invitee') {
    throw StateError('Unknown local fixture role.');
  }
  final owner = role == 'owner';
  final client = Supabase.instance.client;
  await runTripPlanner(
    overrides: [
      authServiceProvider.overrideWithValue(
        _LocalAuthService(
          client,
          owner ? ownerEmail : inviteeEmail,
          owner ? ownerPassword : inviteePassword,
        ),
      ),
    ],
  );
}

class _LocalAuthService extends AuthService {
  _LocalAuthService(this._client, this._email, this._password) : super(_client);
  final SupabaseClient _client;
  final String _email;
  final String _password;

  @override
  Future<bool> signInWithGoogle() async {
    await _client.auth.signInWithPassword(email: _email, password: _password);
    return true;
  }
}

class _SemanticsLifetime with WidgetsBindingObserver {
  _SemanticsLifetime(this.handle);

  final SemanticsHandle handle;
}
