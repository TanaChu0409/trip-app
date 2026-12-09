import 'package:trip_planner_app/features/offline/offline_network.dart';
import 'package:trip_planner_app/features/offline/offline_screen.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_observer.dart';
import 'package:trip_planner_app/core/diagnostics/diagnostic_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart';
import 'package:trip_planner_app/core/router/invite_link_controller.dart';
import 'package:trip_planner_app/features/trips/presentation/invite_accept_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trip_planner_app/features/auth/presentation/auth_screen.dart';
import 'package:trip_planner_app/features/auth/data/auth_provider.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/member_management_screen.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/stop_form_screen.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/trip_detail_screen.dart';
import 'package:trip_planner_app/features/trips/presentation/trips_list_screen.dart';
import 'package:trip_planner_app/features/trips/presentation/archived_trips_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final authStateListenable = ref.watch(authStateListenableProvider);
  final invites = ref.watch(inviteLinkControllerProvider);
  final network = ref.watch(offlineNetworkProvider);

  // Automatic offline navigation is only for cold starts. Redirecting on
  // every network change would dispose any open editor and lose its draft.
  var redirectOnOfflineStart = network.isOffline;

  final router = GoRouter(
    initialLocation: '/trips',
    observers: [DiagnosticObserver()],
    refreshListenable: Listenable.merge([authStateListenable, invites]),
    redirect: (context, state) {
      if (state.matchedLocation == '/diagnostics') return null;
      if (redirectOnOfflineStart) {
        redirectOnOfflineStart = false;
        final offlineRoute = state.matchedLocation == '/offline' ||
            state.matchedLocation.startsWith('/offline/');
        if (!offlineRoute && authStateListenable.isAuthenticated) {
          // Save a pending invitation for when the network returns.
          if (state.matchedLocation.startsWith('/invite/')) {
            invites.redirect(state.matchedLocation, authenticated: true);
          }
          return '/offline';
        }
      }
      return invites.redirect(state.matchedLocation,
          authenticated: authStateListenable.isAuthenticated);
    },
    routes: [
      GoRoute(
          path: '/diagnostics',
          builder: (context, state) => const DiagnosticScreen()),
      GoRoute(
          path: '/invite/:token',
          builder: (context, state) =>
              InviteAcceptScreen(token: state.pathParameters['token']!)),
      GoRoute(
        path: '/auth',
        builder: (context, state) => const AuthScreen(),
      ),
      GoRoute(
        path: '/offline',
        builder: (context, state) => const OfflineScreen(),
        routes: [
          GoRoute(
            path: ':tripId',
            builder: (context, state) => OfflineScreen(
              key: ValueKey(state.pathParameters['tripId']),
              tripId: state.pathParameters['tripId'],
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/trips',
        builder: (context, state) => const TripsListScreen(),
        routes: [
          GoRoute(
            path: 'archived',
            builder: (context, state) => const ArchivedTripsScreen(),
            routes: [
              GoRoute(
                path: ':tripId',
                builder: (context, state) => TripDetailScreen(
                  tripId: state.pathParameters['tripId']!,
                  loadArchivedTrip: true,
                ),
              ),
            ],
          ),
          GoRoute(
            path: ':tripId',
            builder: (context, state) {
              final tripId = state.pathParameters['tripId']!;
              return TripDetailScreen(tripId: tripId, initialDayId: state.uri.queryParameters['dayId']);
            },
            routes: [
              GoRoute(
                path: 'days/:dayId/stops/new',
                builder: (context, state) {
                  final tripId = state.pathParameters['tripId']!;
                  final dayId = state.pathParameters['dayId']!;
                  return StopFormScreen(
                    tripId: tripId,
                    dayId: dayId,
                  );
                },
              ),
              GoRoute(
                path: 'days/:dayId/stops/:stopId/edit',
                builder: (context, state) {
                  final tripId = state.pathParameters['tripId']!;
                  final dayId = state.pathParameters['dayId']!;
                  final stopId = state.pathParameters['stopId']!;
                  return StopFormScreen(
                    tripId: tripId,
                    dayId: dayId,
                    stopId: stopId,
                  );
                },
              ),
              GoRoute(
                path: 'members',
                builder: (context, state) {
                  final tripId = state.pathParameters['tripId']!;
                  return MemberManagementScreen(tripId: tripId);
                },
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
