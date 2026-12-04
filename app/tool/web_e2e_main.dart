import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_errors.dart';
import 'package:trip_planner_app/core/router/invite_link_controller.dart';
import 'package:trip_planner_app/core/supabase/supabase_config.dart';
import 'package:trip_planner_app/main.dart' show runTripPlanner;

// Never compiled by the production build. The browser signs in to disposable
// Auth through the real Dart client, without using Google or changing its UI.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final url = Uri.parse(const String.fromEnvironment('SUPABASE_URL'));
  final inviteBase =
      Uri.parse(const String.fromEnvironment('INVITE_BASE_URL'));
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
  final auth = Supabase.instance.client.auth;
  if (auth.currentSession != null) {
    await runTripPlanner();
    return;
  }

  // The harness login has only a home route. Save any cold-start invitation
  // before that temporary Navigator can replace the URL. The real app then
  // restores it from preferences after authentication.
  final invites = InviteLinkController(await SharedPreferences.getInstance());
  try {
    await invites.initialize();
  } finally {
    invites.dispose();
  }

  Widget signInButton(String role, String email, String password) =>
      FilledButton(
        onPressed: () async {
          await auth.signInWithPassword(email: email, password: password);
          await runTripPlanner();
        },
        child: Text('Sign in as local $role'),
      );

  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              signInButton('owner', ownerEmail, ownerPassword),
              signInButton('invitee', inviteeEmail, inviteePassword),
            ],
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
