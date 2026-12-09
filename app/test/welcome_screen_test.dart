import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/core/router/invite_link_controller.dart';
import 'package:trip_planner_app/features/auth/presentation/auth_screen.dart';
import 'package:trip_planner_app/features/auth/presentation/sample_itinerary_screen.dart';

void main() {
  testWidgets('guest can read the demo and return without a login service', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final invites = InviteLinkController(await SharedPreferences.getInstance());
    final router = GoRouter(
      initialLocation: '/auth',
      routes: [
        GoRoute(path: '/auth', builder: (_, __) => const AuthScreen()),
        GoRoute(
          path: '/sample',
          builder: (_, __) => const SampleItineraryScreen(),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [inviteLinkControllerProvider.overrideWithValue(invites)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('自己排行程，也能和旅伴一起改'), findsOneWidget);
    await tester.tap(find.text('先看範例行程（免登入）'));
    await tester.pumpAndSettle();
    expect(find.text('藍灣兩日小旅行'), findsOneWidget);
    expect(find.text('晨光碼頭'), findsOneWidget);
    expect(find.text('確認加入'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('以 Google 帳號登入'), findsOneWidget);
    expect(invites.pendingRoute, isNull);
    await tester.pumpWidget(const SizedBox());
    router.dispose();
    invites.dispose();
  });

  testWidgets('guest invite prompt contains only sign-in instructions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final invites = InviteLinkController(await SharedPreferences.getInstance());
    final token = 'a' * 64;
    await invites.remember(token);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [inviteLinkControllerProvider.overrideWithValue(invites)],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('你收到一則旅伴邀請'), findsOneWidget);
    expect(find.textContaining('登入後繼續加入'), findsOneWidget);
    expect(find.textContaining(token), findsNothing);
    expect(find.text('確認加入'), findsNothing);
    await tester.tap(find.text('略過這則邀請'));
    await tester.pumpAndSettle();
    expect(find.text('你收到一則旅伴邀請'), findsNothing);
    expect(find.text('自己排行程，也能和旅伴一起改'), findsOneWidget);
    expect(invites.pendingRoute, isNull);
    await tester.pumpWidget(const SizedBox());
    invites.dispose();
  });
}
