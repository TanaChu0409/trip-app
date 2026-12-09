import 'package:trip_planner_app/core/diagnostics/diagnostic_log.dart';
import 'dart:async';
import 'package:trip_planner_app/features/trips/data/trip_invite_link.dart';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/core/supabase/supabase_session_guard.dart';
import 'package:trip_planner_app/core/theme/app_theme.dart';
import 'package:trip_planner_app/features/notifications/services/notification_service.dart';
import 'package:trip_planner_app/features/trip_detail/data/parking_spot_service.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_service.dart';
import 'package:trip_planner_app/features/trips/data/invite_member_result.dart';
import 'package:trip_planner_app/features/trips/data/models/itinerary_export.dart';
import 'package:trip_planner_app/features/trips/data/models/itinerary_import.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_member.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/data/trip_realtime_service.dart';
import 'package:trip_planner_app/features/trips/data/trip_service.dart';
import 'package:trip_planner_app/features/trips/data/trip_snapshot_cache.dart';

class TripStore extends ChangeNotifier {
  TripStore._();

  static final TripStore instance = TripStore._();

  Future<ItineraryExport?> exportItinerary(String tripId) async {
    if (findById(tripId)?.canEdit != true) return null;
    final sessionToken = _sessionToken;
    final payload = await _withSessionGuard(
      () => _tripService.fetchItineraryExport(tripId),
    );
    if (_sessionToken != sessionToken ||
        findById(tripId)?.canEdit != true ||
        payload == null) {
      return null;
    }
    return ItineraryExport.fromJson(payload, tripId: tripId);
  }

  Future<({List<ItineraryImportChange> changes, bool refreshed})> importItinerary(
    String tripId,
    Map<String, dynamic> document, {
    required bool apply,
  }) async {
    if (findById(tripId)?.canEdit != true) {
      throw const FormatException('沒有編輯權限，或旅程已封存。');
    }
    final token = _sessionToken;
    final response = await (apply ? _withSessionGuardNoRetry : _withSessionGuard)(
      () => _tripService.importItinerary(tripId, document, apply: apply),
    );
    if (token != _sessionToken) throw StateError('Session changed');
    final rows = response['changes'];
    if (rows is! List) throw const FormatException('無法讀取匯入結果。');
    final changes = [
      for (final item in rows)
        ItineraryImportChange(
          item['before'] as Map<String, dynamic>?,
          item['after'] as Map<String, dynamic>,
        ),
    ];
    if (!apply || changes.isEmpty) {
      return (changes: changes, refreshed: true);
    }

    final refreshed = await _refreshTripAfterWrite(tripId, token);
    return (changes: changes, refreshed: refreshed);
  }

  /// Refresh a committed single-trip write without resubscribing to Realtime.
  Future<bool> refreshTripAfterWrite(String tripId) =>
      _refreshTripAfterWrite(tripId, _sessionToken);

  Future<bool> _refreshTripAfterWrite(String tripId, int sessionToken) async {
    try {
      if (_isLoading && _loadFuture != null) {
        await _loadFuture!.timeout(const Duration(seconds: 10));
      }
      if (sessionToken != _sessionToken) return false;
      final loaded = await _withSessionGuard(
        () => _tripService.fetchTripById(tripId),
      ).timeout(const Duration(seconds: 10));
      if (sessionToken != _sessionToken || loaded == null) return false;
      final current = findById(tripId);
      if (current == null) return false;
      final committed = _commitTripUpdate(
        loaded.copyWith(permission: current.permission),
      );
      if (committed == null) return false;
      _persistSnapshotInBackground();
      notifyListeners();
      await _refreshTripReminders(committed);
      return true;
    } catch (error, stackTrace) {
      DiagnosticLog.instance.error('重新載入已修改的行程', error, stackTrace);
      return false;
    }
  }

  Future<TripInviteLinkResult> getInviteLink(String tripId) =>
      _withSessionGuard(() => _tripService
          .inviteLinkRpc('get_trip_invite_link', {'p_trip_id': tripId}));

  Future<TripInviteLinkResult> createInviteLink(
          String tripId, TripPermission permission) =>
      _withSessionGuardNoRetry(() => _tripService.inviteLinkRpc(
          'create_trip_invite_link',
          {'p_trip_id': tripId, 'p_permission': permission.name}));

  Future<TripInviteLinkResult> revokeInviteLink(String tripId) =>
      _withSessionGuard(() => _tripService
          .inviteLinkRpc('revoke_trip_invite_link', {'p_trip_id': tripId}));

  Future<TripInviteLinkResult> previewInviteLink(String token) =>
      _withSessionGuard(() => _tripService
          .inviteLinkRpc('preview_trip_invite_link', {'p_token': token}));

  Future<TripInviteLinkResult> acceptInviteLink(String token) async {
    final sessionToken = _sessionToken;
    final result = await _withSessionGuardNoRetry(() => _tripService
        .inviteLinkRpc('accept_trip_invite_link', {'p_token': token}));
    if (_sessionToken != sessionToken) throw StateError('Session changed');
    if (result.status == TripInviteStatus.success ||
        result.status == TripInviteStatus.alreadyMember ||
        result.status == TripInviteStatus.owner) {
      await reloadTrips();
    }
    if (_sessionToken != sessionToken) throw StateError('Session changed');
    if ((result.status == TripInviteStatus.success ||
            result.status == TripInviteStatus.alreadyMember ||
            result.status == TripInviteStatus.owner) &&
        findById(result.tripId ?? '') == null) {
      throw StateError('已接受邀請，但行程載入失敗，請重試。');
    }
    return result;
  }

  final List<TripSummary> _trips = [];
  final Map<String, List<TripMember>> _membersByTripId = {};
  final TripService _tripService = TripService.instance;
  final StopService _stopService = StopService.instance;
  final ParkingSpotService _parkingSpotService = ParkingSpotService.instance;
  final TripRealtimeService _realtimeService = TripRealtimeService.instance;
  final TripSnapshotCache _snapshotCache = TripSnapshotCache.instance;

  Future<void>? _loadFuture;
  Future<void>? _archivedLoadFuture;
  bool _isLoading = false;
  bool _isLoadingArchived = false;
  bool _isInitialized = false;
  bool _areArchivedTripsLoaded = false;
  bool _hasCachedData = false;
  DateTime? _lastSyncedAt;
  Object? _loadError;
  Object? _archivedLoadError;
  String? _cacheUserId;
  final Map<String, bool> _archiveStatesReceivedWhileLoading = {};
  final Map<String, int> _archiveEventGenerations = {};
  final Map<String, TripPermission> _permissionChangesReceivedWhileLoading = {};
  final Set<String> _removedTripIdsReceivedWhileLoading = {};
  final Set<String> _restoredTripIdsBeingLoaded = {};
  final Map<String, bool> _archiveStatesReceivedWhileRestoring = {};
  final Map<String, TripPermission> _permissionChangesReceivedWhileRestoring =
      {};
  final Set<String> _removedTripIdsReceivedWhileRestoring = {};

  /// Monotonically-increasing token that is incremented each time
  /// [clearForSignOut] is called.  [_loadTrips] captures the value at the
  /// start of every load and discards its results if the token has changed by
  /// the time the async work completes (i.e. a sign-out raced the in-flight
  /// load).
  int _sessionToken = 0;

  /// Generation of the active-trip snapshot request. An archived request
  /// captures this after its active prerequisite completes, so an older
  /// archived response cannot overwrite a newer active refresh.
  int _activeLoadGeneration = 0;

  /// Generation of successful local archive or membership mutations. An
  /// archived request captures this before fetching so it cannot restore a
  /// stale archived row after the user restored it or left the trip.
  int _archivedMutationGeneration = 0;

  List<TripSummary> get trips => List<TripSummary>.unmodifiable(_trips);
  List<TripSummary> get activeTrips => List<TripSummary>.unmodifiable(
        _trips.where((trip) => !trip.isArchived),
      );
  List<TripSummary> get archivedTrips => List<TripSummary>.unmodifiable(
        _trips.where((trip) => trip.isArchived),
      );
  bool get isLoading => _isLoading;
  bool get isLoadingArchived => _isLoadingArchived;
  bool get isInitialized => _isInitialized;
  bool get hasCachedData => _hasCachedData;
  bool get isRefreshing => _isLoading && _trips.isNotEmpty;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  Object? get loadError => _loadError;
  Object? get archivedLoadError => _archivedLoadError;

  Future<void> ensureLoaded({bool force = false}) {
    if (_isLoading && _loadFuture != null) {
      return _loadFuture!;
    }
    if (_isInitialized && !force) {
      return Future.value();
    }

    final future = _loadTrips(loadCacheFirst: !force);
    _loadFuture = future;
    return future;
  }

  Future<void> reloadTrips() {
    return ensureLoaded(force: true);
  }

  Future<void> ensureArchivedTripsLoaded({bool force = false}) {
    if (_isLoadingArchived && _archivedLoadFuture != null) {
      return _archivedLoadFuture!;
    }
    if (_areArchivedTripsLoaded && !force) return Future.value();

    final future = _loadArchivedTrips();
    _archivedLoadFuture = future;
    return future;
  }

  TripSummary? findById(String id) {
    for (final trip in _trips) {
      if (trip.id == id) {
        return trip;
      }
    }
    return null;
  }

  TripDay? findDay(String tripId, String dayId) {
    final trip = findById(tripId);
    if (trip == null) {
      return null;
    }

    for (final day in trip.days) {
      if (day.id == dayId) {
        return day;
      }
    }

    return null;
  }

  StopItem? findStop(String tripId, String dayId, String stopId) {
    final day = findDay(tripId, dayId);
    if (day == null) {
      return null;
    }

    for (final stop in day.stops) {
      if (stop.id == stopId) {
        return stop;
      }
    }

    return null;
  }

  Future<StopItem> addStop({
    required String tripId,
    required String dayId,
    required StopItem stop,
    Map<String, String> colorNames = const {},
  }) async {
    return DiagnosticLog.instance.trace('新增地點', () async {
      final location = _findEditableDayLocation(tripId, dayId);
      if (location == null) {
        throw StateError('Trip or day not found, or trip is read-only.');
      }

      final draft =
          _normalizeStopDraft(stop, sortOrder: location.day.stops.length);
      final savedStop =
          await _saveStop(location.day.id, draft, colorNames: colorNames);
      final updatedStops = _normalizeStops([...location.day.stops, savedStop]);
      var updatedTrip = _replaceDayAt(
        location.trip,
        location.dayIndex,
        location.day.copyWith(stops: updatedStops),
      );
      updatedTrip = _withSavedCustomStopColor(updatedTrip, savedStop.color);

      updatedTrip = updatedTrip.copyWith(customColorNames: {
        ...updatedTrip.customColorNames,
        ...colorNames,
      });
      updatedTrip = _commitTripUpdate(updatedTrip) ?? updatedTrip;
      await _withSessionGuard(
        () => _stopService.reorderStops(
          dayId: location.day.id,
          stops: updatedStops,
        ),
      );
      await _refreshTripReminders(updatedTrip);
      _persistSnapshotInBackground();
      notifyListeners();
      return updatedStops.firstWhere((item) => item.id == savedStop.id,
          orElse: () => savedStop);
    });
  }

  Future<StopItem> updateStop({
    required String tripId,
    required String dayId,
    required StopItem stop,
    Map<String, String> colorNames = const {},
    String? targetDayId,
    int? restoreSortOrder,
  }) async {
    return DiagnosticLog.instance.trace('更新地點', () async {
      final location = _findEditableDayLocation(tripId, dayId);
      if (location == null) {
        throw StateError('Trip or day not found, or trip is read-only.');
      }

      final stopIndex =
          location.day.stops.indexWhere((item) => item.id == stop.id);
      if (stopIndex == -1) {
        throw StateError('Stop not found.');
      }

      final existingStop = location.day.stops[stopIndex];
      final targetDay = location.trip.days.firstWhere(
        (day) => day.id == (targetDayId ?? dayId),
        orElse: () => throw StateError('Target day not found.'),
      );
      final draft = _normalizeStopDraft(
        stop.copyWith(id: existingStop.id),
        sortOrder: existingStop.sortOrder,
      );

      final moving = targetDay.id != dayId;
      final savedStop = moving
          ? await _withSessionGuard(() => _stopService.moveStop(
              stopId: existingStop.id!,
              fromDayId: dayId,
              toDayId: targetDay.id,
              stop: draft.copyWith(parkingSpots: const []),
              colorNames: colorNames,
              restoreSortOrder: restoreSortOrder))
          : await _updateStopWithParking(
              previous: existingStop, next: draft, colorNames: colorNames);
      if (moving) {
        late final List<ParkingSpot> savedParking;
        try {
          savedParking = await _syncParkingSpots(
            stopId: existingStop.id!,
            previous: existingStop.parkingSpots,
            next: draft.parkingSpots,
          );
        } catch (_) {
          // The move RPC has committed. Compensate it before surfacing a
          // parking error so the editor can retry from the original day.
          try {
            await _withSessionGuard(() => _stopService.moveStop(
                  stopId: existingStop.id!,
                  fromDayId: targetDay.id,
                  toDayId: location.day.id,
                  stop: existingStop.copyWith(parkingSpots: const []),
                  colorNames: const {},
                  restoreSortOrder: existingStop.sortOrder,
                ));
            final currentParking = await _parkingSpotService
                .fetchParkingSpotsForStop(existingStop.id!);
            await _syncParkingSpots(
              stopId: existingStop.id!,
              previous: currentParking,
              next: existingStop.parkingSpots,
            );
          } catch (rollbackError) {
            DiagnosticLog.instance
                .error('跨天儲存還原失敗', rollbackError, StackTrace.current);
          }
          await reloadTrips();
          rethrow;
        }
        final sourceStops = _normalizeStopsInCurrentOrder(
            [...location.day.stops]..removeAt(stopIndex));
        final destinationStops = _normalizeStops([
          ...targetDay.stops,
          savedStop.copyWith(
            parkingSpots: savedParking,
            photos: existingStop.photos,
            sortOrder: restoreSortOrder ?? targetDay.stops.length,
          ),
        ]);
        var movedTrip = _replaceDayAt(location.trip, location.dayIndex,
            location.day.copyWith(stops: sourceStops));
        final destinationIndex =
            movedTrip.days.indexWhere((day) => day.id == targetDay.id);
        movedTrip = _replaceDayAt(movedTrip, destinationIndex,
            targetDay.copyWith(stops: destinationStops));
        if (savedStop.color != existingStop.color) {
          movedTrip = _withSavedCustomStopColor(movedTrip, savedStop.color);
        }
        movedTrip = movedTrip.copyWith(
            customColorNames: {...movedTrip.customColorNames, ...colorNames});
        movedTrip = _commitTripUpdate(movedTrip) ?? movedTrip;
        await _refreshTripReminders(movedTrip);
        _persistSnapshotInBackground();
        notifyListeners();
        return destinationStops.firstWhere((item) => item.id == savedStop.id);
      }

      final nextStops = [...location.day.stops]..[stopIndex] = savedStop;
      final updatedStops = existingStop.timeLabel == savedStop.timeLabel
          ? _normalizeStopsInCurrentOrder(nextStops)
          : _normalizeStops(nextStops);
      var updatedTrip = _replaceDayAt(
        location.trip,
        location.dayIndex,
        location.day.copyWith(stops: updatedStops),
      );
      if (savedStop.color != existingStop.color) {
        updatedTrip = _withSavedCustomStopColor(updatedTrip, savedStop.color);
      }

      updatedTrip = updatedTrip.copyWith(customColorNames: {
        ...updatedTrip.customColorNames,
        ...colorNames,
      });
      updatedTrip = _commitTripUpdate(updatedTrip) ?? updatedTrip;
      await _withSessionGuard(
        () => _stopService.reorderStops(
          dayId: location.day.id,
          stops: updatedStops,
        ),
      );
      await _refreshTripReminders(updatedTrip);
      _persistSnapshotInBackground();
      notifyListeners();
      return updatedStops.firstWhere((item) => item.id == savedStop.id,
          orElse: () => savedStop);
    });
  }

  Future<void> reorderStops({
    required String tripId,
    required String dayId,
    required int oldIndex,
    required int newIndex,
  }) async {
    return DiagnosticLog.instance.trace('排序地點', () async {
      final location = _findEditableDayLocation(tripId, dayId);
      if (location == null) {
        throw StateError('Trip or day not found, or trip is read-only.');
      }

      final stops = [...location.day.stops];
      if (oldIndex < 0 ||
          oldIndex >= stops.length ||
          newIndex < 0 ||
          newIndex > stops.length) {
        return;
      }

      var targetIndex = newIndex;
      if (oldIndex < targetIndex) {
        targetIndex -= 1;
      }

      final movedStop = stops.removeAt(oldIndex);
      stops.insert(targetIndex, movedStop);
      final reorderedStops = _normalizeStopsInCurrentOrder(stops);
      var updatedTrip = _replaceDayAt(
        location.trip,
        location.dayIndex,
        location.day.copyWith(stops: reorderedStops),
      );

      updatedTrip = _commitTripUpdate(updatedTrip) ?? updatedTrip;
      await _withSessionGuard(
        () => _stopService.reorderStops(
          dayId: location.day.id,
          stops: reorderedStops,
        ),
      );
      await _refreshTripReminders(updatedTrip);
      _persistSnapshotInBackground();
      notifyListeners();
    });
  }

  Future<bool> deleteStop({
    required String tripId,
    required String dayId,
    required String stopId,
  }) async {
    return DiagnosticLog.instance.trace('刪除地點', () async {
      final location = _findEditableDayLocation(tripId, dayId);
      if (location == null) {
        return false;
      }

      final stopIndex =
          location.day.stops.indexWhere((item) => item.id == stopId);
      if (stopIndex == -1) {
        return false;
      }

      final stop = location.day.stops[stopIndex];
      if (stop.id == null || stop.id!.isEmpty) {
        return false;
      }

      await _withSessionGuard(() => _stopService.deleteStop(stop.id!));
      final updatedStops = _normalizeStopsInCurrentOrder(
          [...location.day.stops]..removeAt(stopIndex));
      var updatedTrip = _replaceDayAt(
        location.trip,
        location.dayIndex,
        location.day.copyWith(stops: updatedStops),
      );

      updatedTrip = _commitTripUpdate(updatedTrip) ?? updatedTrip;
      await _withSessionGuard(
        () => _stopService.reorderStops(
          dayId: location.day.id,
          stops: updatedStops,
        ),
      );
      await _refreshTripReminders(updatedTrip);
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  /// Update the in-memory photo list for a stop after uploads/deletions.
  /// Does NOT touch the database — photo persistence is handled by
  /// [StopPhotoService] before this is called.
  void updateStopPhotos({
    required String tripId,
    required String dayId,
    required String stopId,
    required List<StopPhoto> photos,
  }) {
    final location = _findEditableDayLocation(tripId, dayId);
    if (location == null) return;

    final stopIndex =
        location.day.stops.indexWhere((item) => item.id == stopId);
    if (stopIndex == -1) return;

    final updatedStop = location.day.stops[stopIndex].copyWith(photos: photos);
    final updatedTrip = _replaceDayAt(
      location.trip,
      location.dayIndex,
      location.day.copyWith(
        stops: [...location.day.stops]..[stopIndex] = updatedStop,
      ),
    );
    _trips[location.tripIndex] = updatedTrip;
    _persistSnapshotInBackground();
    notifyListeners();
  }

  Future<ParkingSpot> addParkingSpot({
    required String tripId,
    required String dayId,
    required String stopId,
    required ParkingSpot parkingSpot,
  }) async {
    return DiagnosticLog.instance.trace('新增停車場', () async {
      final stop = findStop(tripId, dayId, stopId);
      if (stop == null) {
        throw StateError('Stop not found.');
      }

      final savedStop = await updateStop(
        tripId: tripId,
        dayId: dayId,
        stop: stop.copyWith(parkingSpots: [...stop.parkingSpots, parkingSpot]),
      );

      return savedStop.parkingSpots.last;
    });
  }

  Future<void> updateParkingSpot({
    required String tripId,
    required String dayId,
    required String stopId,
    required ParkingSpot parkingSpot,
  }) async {
    return DiagnosticLog.instance.trace('更新停車場', () async {
      final stop = findStop(tripId, dayId, stopId);
      if (stop == null) {
        throw StateError('Stop not found.');
      }

      final parkingIndex =
          stop.parkingSpots.indexWhere((item) => item.id == parkingSpot.id);
      if (parkingIndex == -1) {
        throw StateError('Parking spot not found.');
      }

      final updatedParkingSpots = [...stop.parkingSpots]..[parkingIndex] =
          parkingSpot;
      await updateStop(
        tripId: tripId,
        dayId: dayId,
        stop: stop.copyWith(parkingSpots: updatedParkingSpots),
      );
    });
  }

  Future<void> removeParkingSpot({
    required String tripId,
    required String dayId,
    required String stopId,
    required String parkingSpotId,
  }) async {
    return DiagnosticLog.instance.trace('刪除停車場', () async {
      final stop = findStop(tripId, dayId, stopId);
      if (stop == null) {
        throw StateError('Stop not found.');
      }

      final updatedParkingSpots =
          stop.parkingSpots.where((item) => item.id != parkingSpotId).toList();
      await updateStop(
        tripId: tripId,
        dayId: dayId,
        stop: stop.copyWith(parkingSpots: updatedParkingSpots),
      );
    });
  }

  Future<TripSummary> createTrip({
    required String title,
    required DateTime startDate,
    required DateTime endDate,
    String? color,
    Map<String, String> colorNames = const {},
  }) async {
    return DiagnosticLog.instance.trace('建立旅程', () async {
      final trip = await _withSessionGuardNoRetry(
        () => _tripService.createTrip(
          title: title,
          startDate: startDate,
          endDate: endDate,
          color: color,
          colorNames: colorNames,
        ),
      );

      _trips.insert(0, trip);
      await NotificationService.instance.scheduleTripReminders(trip);
      _persistSnapshotInBackground();
      notifyListeners();
      return trip;
    });
  }

  /// Invite a user to a trip by their email address (owner-only).
  Future<InviteMemberResult> inviteMemberByEmail(
    String tripId,
    String email,
    TripPermission permission,
  ) async {
    return DiagnosticLog.instance.trace('邀請成員', () async {
      return _withSessionGuardNoRetry(
        () => _tripService.inviteMemberByEmail(tripId, email, permission),
      );
    }, isSuccess: (result) => result.isSuccess);
  }

  Future<bool> deleteTrip(String tripId) async {
    return DiagnosticLog.instance.trace('刪除旅程', () async {
      final index = _trips.indexWhere(
          (trip) => trip.id == tripId && trip.role == TripRole.owner);
      if (index == -1) {
        return false;
      }

      final deleted =
          await _withSessionGuard(() => _tripService.deleteOwnedTrip(tripId));
      if (!deleted) {
        return false;
      }

      _trips.removeAt(index);
      await NotificationService.instance.cancelTripReminders(tripId);
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  Future<bool> setTripArchived(String tripId, bool isArchived) async {
    return DiagnosticLog.instance.trace('封存或還原旅程', () async {
      final index = _trips.indexWhere(
        (trip) => trip.id == tripId && trip.role == TripRole.owner,
      );
      if (index == -1) return false;

      final archiveEventGeneration = _archiveEventGenerations[tripId] ?? 0;

      final updated = await _withSessionGuard(
        () => _tripService.setOwnedTripArchived(tripId, isArchived),
      );
      if (!updated) return false;

      _archivedMutationGeneration++;

      // A newer archive event may have arrived from another device while this
      // RPC was pending. Its state is authoritative, so do not overwrite it
      // with the older local request after the response returns.
      if ((_archiveEventGenerations[tripId] ?? 0) != archiveEventGeneration) {
        return true;
      }

      final updatedIndex = _trips.indexWhere(
        (trip) => trip.id == tripId && trip.role == TripRole.owner,
      );
      if (updatedIndex == -1) return false;

      final trip = _trips[updatedIndex].copyWith(isArchived: isArchived);
      _trips[updatedIndex] = trip;
      if (isArchived) {
        await NotificationService.instance.cancelTripReminders(tripId);
      } else {
        await NotificationService.instance.scheduleTripReminders(trip);
      }
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  Future<bool> leaveSharedTrip(String tripId) async {
    return DiagnosticLog.instance.trace('退出旅程', () async {
      final index = _trips.indexWhere(
          (trip) => trip.id == tripId && trip.role == TripRole.guest);
      if (index == -1) {
        return false;
      }

      final left =
          await _withSessionGuard(() => _tripService.leaveSharedTrip(tripId));
      if (!left) {
        return false;
      }

      _archivedMutationGeneration++;
      final updatedIndex = _trips.indexWhere(
        (trip) => trip.id == tripId && trip.role == TripRole.guest,
      );
      if (updatedIndex == -1) {
        // The Realtime membership DELETE can win the race with the REST
        // response. The backend removal still succeeded, so report success.
        _membersByTripId.remove(tripId);
        return true;
      }

      _trips.removeAt(updatedIndex);
      await NotificationService.instance.cancelTripReminders(tripId);
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  /// Returns false only when the write succeeded but refreshing failed.
  Future<bool> updateTripDetails(
    String tripId, {
    required String title,
    required DateTime startDate,
    required DateTime endDate,
    required String? color,
    Map<String, String> colorNames = const {},
  }) async {
    final token = _sessionToken;
    if (findById(tripId)?.canEdit != true) {
      throw StateError('你目前沒有編輯此旅程的權限。');
    }
    await _withSessionGuardNoRetry(() => _tripService.updateTripDetails(tripId,
        title: title,
        startDate: startDate,
        endDate: endDate,
        color: color,
        colorNames: colorNames));
    try {
      final trip =
          await _withSessionGuard(() => _tripService.fetchTripById(tripId));
      if (token != _sessionToken || trip == null) return false;
      final current = findById(tripId);
      if (current == null) return false;
      final committed = _commitTripUpdate(
        trip.copyWith(permission: current.permission),
      );
      if (committed == null) return false;
      _persistSnapshotInBackground();
      notifyListeners();
      await NotificationService.instance.cancelTripReminders(tripId);
      final latest = findById(tripId);
      if (token == _sessionToken && latest != null && !latest.isArchived) {
        await NotificationService.instance.scheduleTripReminders(latest);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateTripColor(String tripId, String? color,
      {Map<String, String> colorNames = const {}}) async {
    return DiagnosticLog.instance.trace('更新旅程顏色', () async {
      final index = _trips.indexWhere(
        (trip) => trip.id == tripId && trip.canEdit,
      );
      if (index == -1) {
        return false;
      }

      await _withSessionGuard(() =>
          _tripService.updateTripColor(tripId, color, colorNames: colorNames));
      _trips[index] = _trips[index].copyWith(color: color, customColorNames: {
        ..._trips[index].customColorNames,
        ...colorNames,
      });
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  Future<bool> removeCustomStopColor(String tripId, String color) async {
    return DiagnosticLog.instance.trace('移除色票', () async {
      final index = _trips.indexWhere(
        (trip) => trip.id == tripId && trip.canEdit,
      );
      if (index == -1) return false;
      await _withSessionGuard(
        () => _tripService.removeCustomStopColor(tripId, color),
      );
      final current = _trips[index];
      _trips[index] = current.copyWith(
        customStopColors: current.customStopColors
            .where((item) => item != color)
            .toList(growable: false),
      );
      _persistSnapshotInBackground();
      notifyListeners();
      return true;
    });
  }

  TripSummary _withSavedCustomStopColor(TripSummary trip, String? color) {
    if (color == null || TripColors.presets.any((item) => item.hex == color)) {
      return trip;
    }
    if (trip.customStopColors.contains(color)) return trip;
    return trip.copyWith(customStopColors: [...trip.customStopColors, color]);
  }

  /// Fetch the member list for [tripId] (owner-only operation).
  Future<List<TripMember>> fetchTripMembers(String tripId) async {
    return DiagnosticLog.instance.trace('載入成員', () async {
      await _ensureTripIsActive(tripId);
      final members =
          await _withSessionGuard(() => _tripService.fetchTripMembers(tripId));
      _membersByTripId[tripId] = members;
      return members;
    });
  }

  List<TripMember>? cachedMembers(String tripId) => _membersByTripId[tripId];

  /// Update a member's permission (owner-only).
  Future<void> updateMemberPermission(
    String tripId,
    String userId,
    TripPermission permission,
  ) async {
    return DiagnosticLog.instance.trace('調整成員權限', () async {
      await _ensureTripIsActive(tripId);
      await _withSessionGuard(
        () => _tripService.updateMemberPermission(tripId, userId, permission),
      );
      final members = _membersByTripId[tripId];
      if (members != null) {
        _membersByTripId[tripId] = [
          for (final m in members)
            m.userId == userId ? m.copyWith(permission: permission) : m,
        ];
        notifyListeners();
      }
    });
  }

  /// Remove a member from the trip (owner-only).
  Future<void> removeMember(String tripId, String userId) async {
    return DiagnosticLog.instance.trace('移除成員', () async {
      await _ensureTripIsActive(tripId);
      await _withSessionGuard(() => _tripService.removeMember(tripId, userId));
      final members = _membersByTripId[tripId];
      if (members != null) {
        _membersByTripId[tripId] =
            members.where((m) => m.userId != userId).toList();
        notifyListeners();
      }
    });
  }

  void resetForTests() {
    _sessionToken++;
    _trips.clear();
    _membersByTripId.clear();
    _archiveStatesReceivedWhileLoading.clear();
    _archiveEventGenerations.clear();
    _permissionChangesReceivedWhileLoading.clear();
    _removedTripIdsReceivedWhileLoading.clear();
    _restoredTripIdsBeingLoaded.clear();
    _archiveStatesReceivedWhileRestoring.clear();
    _permissionChangesReceivedWhileRestoring.clear();
    _removedTripIdsReceivedWhileRestoring.clear();
    NotificationService.instance.resetForTests();
    _realtimeService.unsubscribe();
    _loadFuture = null;
    _archivedLoadFuture = null;
    _isLoading = false;
    _isLoadingArchived = false;
    _isInitialized = false;
    _areArchivedTripsLoaded = false;
    _hasCachedData = false;
    _lastSyncedAt = null;
    _loadError = null;
    _archivedLoadError = null;
    _cacheUserId = null;
    _activeLoadGeneration = 0;
    _archivedMutationGeneration = 0;
    notifyListeners();
  }

  /// Clears all cached data and cancels the Realtime subscription.
  /// Call this whenever the current user signs out so that the next user
  /// starts with a clean slate and the old Realtime channel is released.
  ///
  /// The session token is incremented synchronously before any async work so
  /// that any in-flight [_loadTrips] call will see the changed token and
  /// discard its results rather than repopulating the store.
  Future<void> clearForSignOut() async {
    _sessionToken++; // synchronous – happens before any await
    final userIdToClear =
        _cacheUserId ?? Supabase.instance.client.auth.currentUser?.id;
    await _realtimeService.unsubscribe();
    if (userIdToClear != null) {
      await _snapshotCache.clearForUser(userIdToClear);
    }
    _trips.clear();
    _membersByTripId.clear();
    _archiveStatesReceivedWhileLoading.clear();
    _archiveEventGenerations.clear();
    _permissionChangesReceivedWhileLoading.clear();
    _removedTripIdsReceivedWhileLoading.clear();
    _restoredTripIdsBeingLoaded.clear();
    _archiveStatesReceivedWhileRestoring.clear();
    _permissionChangesReceivedWhileRestoring.clear();
    _removedTripIdsReceivedWhileRestoring.clear();
    NotificationService.instance.clearTrackedReminders();
    _loadFuture = null;
    _archivedLoadFuture = null;
    _isLoading = false;
    _isLoadingArchived = false;
    _isInitialized = false;
    _areArchivedTripsLoaded = false;
    _hasCachedData = false;
    _lastSyncedAt = null;
    _loadError = null;
    _archivedLoadError = null;
    _cacheUserId = null;
    _activeLoadGeneration = 0;
    _archivedMutationGeneration = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    // Flutter's dispose() is synchronous and cannot be made async.
    // unsubscribe() is fire-and-forget here; errors are caught and logged so
    // they don't become noisy unhandled zone-level exceptions during teardown.
    // The main cleanup path for production code is clearForSignOut(), which
    // does await the unsubscribe.
    unawaited(
      _realtimeService.unsubscribe().catchError((Object error, StackTrace st) {
        DiagnosticLog.instance.error('結束即時同步', error, st);
        debugPrint('TripStore.dispose: unsubscribe failed: $error');
      }),
    );
    super.dispose();
  }

  Future<void> _loadTrips({required bool loadCacheFirst}) async {
    return DiagnosticLog.instance.trace('載入或同步旅程', () async {
      // Capture the session token at the start.  If clearForSignOut() is called
      // while this load is in-flight, the token will be incremented and we will
      // discard the stale results rather than repopulating the store.
      final token = _sessionToken;
      _activeLoadGeneration++;
      Session? session;
      try {
        session = Supabase.instance.client.auth.currentSession;
      } catch (error, stackTrace) {
        DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
        _loadError = error;
        _isInitialized = true;
        _isLoading = false;
        _loadFuture = null;
        notifyListeners();
        return;
      }
      var userId = session?.user.id;
      if (userId == null || userId.isEmpty) {
        await _handleExpiredSession();
        return;
      }
      if (session!.isExpired &&
          !await SupabaseSessionGuard.refreshCurrentSessionIfExpired()) {
        _cacheUserId = userId;
        await _handleExpiredSession();
        return;
      }
      session = Supabase.instance.client.auth.currentSession;
      if (session == null || session.isExpired) {
        _cacheUserId = userId;
        await _handleExpiredSession();
        return;
      }
      userId = session.user.id;
      if (userId.isEmpty) {
        await _handleExpiredSession();
        return;
      }
      _cacheUserId = userId;

      if (loadCacheFirst && !_isInitialized && _trips.isEmpty) {
        await _loadCachedSnapshot(userId: userId, token: token);
        if (_sessionToken != token) return;
      }

      _isLoading = true;
      notifyListeners();

      try {
        try {
          await _realtimeService.subscribe(
            onPermissionChanged: _onPermissionChanged,
            onRemovedFromTrip: _onRemovedFromTrip,
            onArchivedChanged: _onArchivedChanged,
          );
        } catch (error, stackTrace) {
          DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
          // Realtime improves freshness but must not prevent the REST-backed
          // trip list from loading when WebSocket access is unavailable.
          debugPrint('Trip Realtime subscription unavailable: $error');
        }
        // A local archive, restore, or leave operation can complete while this
        // request is hydrating an older active snapshot. Retry instead of
        // reporting a successful refresh with a discarded, stale response.
        late List<TripSummary> loadedTrips;
        while (true) {
          final archivedMutationGeneration = _archivedMutationGeneration;
          loadedTrips = await _withSessionGuard(
            () => _tripService.fetchTripsForCurrentUser(isArchived: false),
          );
          if (_sessionToken != token) return;
          if (_archivedMutationGeneration == archivedMutationGeneration) break;
        }

        final activeIds = {for (final trip in loadedTrips) trip.id};
        // Keep archived cache entries that the active endpoint cannot confirm.
        // If the active response contains an ID, it is authoritative: the trip
        // was restored and must replace its cached archived version.
        final archivedById = <String, TripSummary>{
          for (final trip in _trips.where(
            (trip) => trip.isArchived && !activeIds.contains(trip.id),
          ))
            trip.id: trip,
        };
        _trips
          ..clear()
          ..addAll(
              loadedTrips.where((trip) => !archivedById.containsKey(trip.id)))
          ..addAll(archivedById.values);
        _areArchivedTripsLoaded = false;
        _archivedLoadError = null;
        if (_applyRealtimeChangesReceivedWhileLoading()) {
          _persistSnapshotInBackground();
        }
        _loadError = null;
        _isInitialized = true;
        _hasCachedData = false;
        NotificationService.instance.clearTrackedReminders();
        for (final trip in _trips.where((trip) => !trip.isArchived)) {
          await NotificationService.instance.scheduleTripReminders(trip);
        }
        // Guard again: reminders scheduling is also async.
        if (_sessionToken != token) return;

        final syncedAt = DateTime.now();
        await _snapshotCache.saveForUser(userId, _trips, savedAt: syncedAt);
        _lastSyncedAt = syncedAt;

        // Final guard: drop the notifyListeners() if the session changed.
        if (_sessionToken != token) return;
      } catch (error, stackTrace) {
        DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
        if (_sessionToken != token) return;
        if (SupabaseSessionGuard.isSessionExpiredError(error)) {
          await _handleExpiredSession();
          return;
        }
        _loadError = error;
        _isInitialized = true;
      } finally {
        if (_sessionToken == token) {
          _isLoading = false;
          if (_applyRealtimeChangesReceivedWhileLoading()) {
            _persistSnapshotInBackground();
          }
          _loadFuture = null;
          notifyListeners();
        }
      }
    }, isSuccess: (_) => _loadError == null);
  }

  Future<void> _loadArchivedTrips() async {
    return DiagnosticLog.instance.trace('載入封存旅程', () async {
      final token = _sessionToken;
      _isLoadingArchived = true;
      notifyListeners();
      try {
        await ensureLoaded();
        if (_sessionToken != token || !_isInitialized) return;

        // The archived subset can only replace the in-memory active subset if
        // no newer active refresh has begun since this request's prerequisite
        // active load completed.
        final activeLoadGeneration = _activeLoadGeneration;
        final archivedMutationGeneration = _archivedMutationGeneration;

        final loadedTrips = await _withSessionGuard(
          () => _tripService.fetchTripsForCurrentUser(isArchived: true),
        );
        if (_sessionToken != token ||
            _activeLoadGeneration != activeLoadGeneration ||
            _archivedMutationGeneration != archivedMutationGeneration) {
          return;
        }

        final loadedById = <String, TripSummary>{
          for (final trip in loadedTrips) trip.id: trip,
        };
        // This response is the authoritative archived subset. Replace matching
        // stale active rows as well as previously loaded archived rows.
        for (final trip in _trips.where(
          (trip) => !trip.isArchived && loadedById.containsKey(trip.id),
        )) {
          unawaited(NotificationService.instance.cancelTripReminders(trip.id));
        }
        _trips.removeWhere(
          (trip) => trip.isArchived || loadedById.containsKey(trip.id),
        );
        _trips.addAll(loadedById.values);
        _areArchivedTripsLoaded = true;
        _archivedLoadError = null;
        _applyRealtimeChangesReceivedWhileLoading();
        _persistSnapshotInBackground();
      } catch (error, stackTrace) {
        DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
        if (_sessionToken != token) return;
        _archivedLoadError = error;
      } finally {
        if (_sessionToken == token) {
          _isLoadingArchived = false;
          if (_applyRealtimeChangesReceivedWhileLoading()) {
            _persistSnapshotInBackground();
          }
          _archivedLoadFuture = null;
          notifyListeners();
        }
      }
    }, isSuccess: (_) => _archivedLoadError == null);
  }

  Future<void> _loadCachedSnapshot({
    required String userId,
    required int token,
  }) async {
    final snapshot = await _snapshotCache.loadForUser(userId);
    if (_sessionToken != token || snapshot == null) {
      return;
    }

    _trips
      ..clear()
      ..addAll(snapshot.trips);
    _isInitialized = true;
    _hasCachedData = true;
    _lastSyncedAt = snapshot.savedAt;
    _loadError = null;
    notifyListeners();
  }

  void _persistSnapshotInBackground() {
    String? userId = _cacheUserId;
    if (userId == null || userId.isEmpty) {
      try {
        userId = Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {
        return;
      }
    }
    if (userId == null || userId.isEmpty) {
      return;
    }

    final tripsSnapshot = List<TripSummary>.unmodifiable(_trips);
    final savedAt = DateTime.now();
    _lastSyncedAt = savedAt;
    _hasCachedData = false;
    unawaited(
      _snapshotCache
          .saveForUser(userId, tripsSnapshot, savedAt: savedAt)
          .catchError((Object error, StackTrace stackTrace) {
        DiagnosticLog.instance.error('儲存本機快取', error, stackTrace);
        debugPrint('Failed to persist trip snapshot: $error');
      }),
    );
  }

  Future<T> _withSessionGuard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (error, stackTrace) {
      DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
      if (!SupabaseSessionGuard.isSessionExpiredError(error)) {
        rethrow;
      }
      if (await SupabaseSessionGuard.refreshCurrentSessionIfExpired(
        forceRefresh: true,
      )) {
        DiagnosticLog.instance.event(DiagnosticKind.operation, '登入刷新後重試');
        try {
          return await action();
        } catch (retryError, retryStackTrace) {
          DiagnosticLog.instance.error('重試失敗', retryError, retryStackTrace);
          if (SupabaseSessionGuard.isSessionExpiredError(retryError)) {
            await _handleExpiredSession();
          }
          Error.throwWithStackTrace(retryError, retryStackTrace);
        }
      }
      await _handleExpiredSession();
      rethrow;
    }
  }

  Future<T> _withSessionGuardNoRetry<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (error, stackTrace) {
      DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
      if (!SupabaseSessionGuard.isSessionExpiredError(error)) {
        rethrow;
      }
      if (!await SupabaseSessionGuard.refreshCurrentSessionIfExpired(
        forceRefresh: true,
      )) {
        await _handleExpiredSession();
      }
      rethrow;
    }
  }

  Future<void> _handleExpiredSession() async {
    final userId =
        _cacheUserId ?? Supabase.instance.client.auth.currentUser?.id;
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (error, stackTrace) {
      DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
      debugPrint('Failed to sign out after expired session: $error');
    }

    await clearForSignOut();
    if (userId != null && userId != _cacheUserId) {
      await _snapshotCache.clearForUser(userId);
    }
  }

  void _onPermissionChanged(String tripId, TripPermission permission) {
    if (_restoredTripIdsBeingLoaded.contains(tripId)) {
      _permissionChangesReceivedWhileRestoring[tripId] = permission;
      return;
    }
    if (_isLoading || _isLoadingArchived) {
      _permissionChangesReceivedWhileLoading[tripId] = permission;
      return;
    }
    final index = _trips.indexWhere((t) => t.id == tripId);
    if (index == -1) return;
    _trips[index] = _trips[index].copyWith(permission: permission);
    _persistSnapshotInBackground();
    notifyListeners();
  }

  void _onRemovedFromTrip(String tripId) {
    if (_restoredTripIdsBeingLoaded.contains(tripId)) {
      _removedTripIdsReceivedWhileRestoring.add(tripId);
    }
    if (_isLoading || _isLoadingArchived) {
      _removedTripIdsReceivedWhileLoading.add(tripId);
      return;
    }
    final index = _trips.indexWhere((t) => t.id == tripId);
    if (index == -1) return;
    _trips.removeAt(index);
    _membersByTripId.remove(tripId);
    NotificationService.instance.cancelTripReminders(tripId);
    _persistSnapshotInBackground();
    notifyListeners();
  }

  void _onArchivedChanged(String tripId, bool isArchived) {
    _archiveEventGenerations[tripId] =
        (_archiveEventGenerations[tripId] ?? 0) + 1;
    if (_restoredTripIdsBeingLoaded.contains(tripId)) {
      _archiveStatesReceivedWhileRestoring[tripId] = isArchived;
      return;
    }
    if (_isLoading || _isLoadingArchived) {
      _archiveStatesReceivedWhileLoading[tripId] = isArchived;
      return;
    }
    final index = _trips.indexWhere((trip) => trip.id == tripId);
    if (index == -1) {
      unawaited(_loadTripForArchiveEvent(tripId));
      return;
    }
    if (_trips[index].isArchived == isArchived) return;

    final trip = _trips[index].copyWith(isArchived: isArchived);
    _trips[index] = trip;
    if (isArchived) {
      unawaited(NotificationService.instance.cancelTripReminders(tripId));
    } else {
      unawaited(NotificationService.instance.scheduleTripReminders(trip));
    }
    _persistSnapshotInBackground();
    notifyListeners();
  }

  bool _applyRealtimeChangesReceivedWhileLoading() {
    if (_archiveStatesReceivedWhileLoading.isEmpty &&
        _permissionChangesReceivedWhileLoading.isEmpty &&
        _removedTripIdsReceivedWhileLoading.isEmpty) {
      return false;
    }
    var changed = false;
    for (final entry in _archiveStatesReceivedWhileLoading.entries) {
      final index = _trips.indexWhere((trip) => trip.id == entry.key);
      if (index == -1) {
        unawaited(_loadTripForArchiveEvent(entry.key));
        continue;
      }
      if (_trips[index].isArchived == entry.value) continue;
      final trip = _trips[index].copyWith(isArchived: entry.value);
      _trips[index] = trip;
      changed = true;
      if (entry.value) {
        unawaited(NotificationService.instance.cancelTripReminders(entry.key));
      } else {
        unawaited(NotificationService.instance.scheduleTripReminders(trip));
      }
    }
    for (final entry in _permissionChangesReceivedWhileLoading.entries) {
      if (_removedTripIdsReceivedWhileLoading.contains(entry.key)) continue;
      final index = _trips.indexWhere((trip) => trip.id == entry.key);
      if (index == -1 || _trips[index].permission == entry.value) continue;
      _trips[index] = _trips[index].copyWith(permission: entry.value);
      changed = true;
    }
    for (final tripId in _removedTripIdsReceivedWhileLoading) {
      final index = _trips.indexWhere((trip) => trip.id == tripId);
      if (index == -1) continue;
      _trips.removeAt(index);
      _membersByTripId.remove(tripId);
      unawaited(NotificationService.instance.cancelTripReminders(tripId));
      changed = true;
    }
    // Either response can still be based on a snapshot older than these
    // Realtime events. Replay them after the other overlapping load commits;
    // only then is it safe to discard the buffered changes.
    if (!_isLoading && !_isLoadingArchived) {
      _archiveStatesReceivedWhileLoading.clear();
      _permissionChangesReceivedWhileLoading.clear();
      _removedTripIdsReceivedWhileLoading.clear();
    }
    return changed;
  }

  Future<void> _loadTripForArchiveEvent(String tripId) async {
    if (!_restoredTripIdsBeingLoaded.add(tripId)) return;
    final token = _sessionToken;
    try {
      final trip = await _withSessionGuard(
        () => _tripService.fetchTripById(tripId),
      );
      if (_sessionToken != token ||
          trip == null ||
          (_archiveStatesReceivedWhileRestoring.containsKey(tripId) &&
              trip.isArchived !=
                  _archiveStatesReceivedWhileRestoring[tripId]) ||
          _removedTripIdsReceivedWhileRestoring.contains(tripId)) {
        return;
      }

      final restoredPermission =
          _permissionChangesReceivedWhileRestoring[tripId];
      final eventTrip = restoredPermission == null
          ? trip
          : trip.copyWith(permission: restoredPermission);
      final index = _trips.indexWhere((item) => item.id == tripId);
      if (index == -1) {
        _trips.add(eventTrip);
      } else {
        _trips[index] = eventTrip;
      }
      if (!eventTrip.isArchived) {
        unawaited(
          NotificationService.instance.scheduleTripReminders(eventTrip),
        );
      }
      _persistSnapshotInBackground();
      notifyListeners();
    } catch (error, stackTrace) {
      DiagnosticLog.instance.error('旅程資料處理', error, stackTrace);
      // A later full refresh will retry this best-effort Realtime repair.
      debugPrint('Failed to load trip for archive event $tripId: $error');
    } finally {
      _restoredTripIdsBeingLoaded.remove(tripId);
      _archiveStatesReceivedWhileRestoring.remove(tripId);
      _permissionChangesReceivedWhileRestoring.remove(tripId);
      _removedTripIdsReceivedWhileRestoring.remove(tripId);
    }
  }

  Future<void> _refreshTripReminders(TripSummary trip) async {
    final currentTrip = findById(trip.id);
    if (currentTrip == null || currentTrip.isArchived) return;
    await NotificationService.instance.scheduleTripReminders(currentTrip);
  }

  Future<void> _ensureTripIsActive(String tripId) async {
    await ensureLoaded();
    final trip = findById(tripId) ??
        await _withSessionGuard(() => _tripService.fetchTripById(tripId));
    if (trip == null || trip.isArchived) {
      throw StateError('Archived trips cannot manage members.');
    }
  }

  Future<StopItem> _saveStop(String dayId, StopItem stop,
      {Map<String, String> colorNames = const {}}) async {
    final createdStop = await _withSessionGuardNoRetry(
      () => _stopService.createStop(
        dayId: dayId,
        stop: stop.copyWith(id: null, parkingSpots: const []),
        colorNames: colorNames,
      ),
    );
    final parkingSpots = await _syncParkingSpots(
      stopId: createdStop.id!,
      previous: const [],
      next: stop.parkingSpots,
    );
    return createdStop.copyWith(
      parkingSpots: parkingSpots,
      photos: stop.photos,
      sortOrder: stop.sortOrder,
    );
  }

  Future<StopItem> _updateStopWithParking({
    required StopItem previous,
    required StopItem next,
    Map<String, String> colorNames = const {},
  }) async {
    if (next.id == null || next.id!.isEmpty) {
      throw StateError('Stop id is required for update.');
    }

    final updatedStop = await _withSessionGuard(
      () => _stopService.updateStop(next.copyWith(parkingSpots: const []),
          colorNames: colorNames),
    );
    final parkingSpots = await _syncParkingSpots(
      stopId: next.id!,
      previous: previous.parkingSpots,
      next: next.parkingSpots,
    );
    return updatedStop.copyWith(
      parkingSpots: parkingSpots,
      photos: next.photos,
      sortOrder: next.sortOrder,
    );
  }

  Future<List<ParkingSpot>> _syncParkingSpots({
    required String stopId,
    required List<ParkingSpot> previous,
    required List<ParkingSpot> next,
  }) async {
    final normalized = _normalizeParkingSpots(next);
    final previousIds =
        previous.map((item) => item.id).whereType<String>().toSet();

    // Create / update all spots in parallel to reduce round-trip latency.
    final saved = await Future.wait(
      normalized.map((parkingSpot) async {
        if (parkingSpot.id != null && previousIds.contains(parkingSpot.id)) {
          final updated = await _withSessionGuard(
            () => _parkingSpotService.updateParkingSpot(parkingSpot),
          );
          return updated.copyWith(sortOrder: parkingSpot.sortOrder);
        } else {
          final created = await _withSessionGuardNoRetry(
            () => _parkingSpotService.createParkingSpot(
              stopId: stopId,
              parkingSpot: parkingSpot.copyWith(id: null),
            ),
          );
          return created.copyWith(sortOrder: parkingSpot.sortOrder);
        }
      }),
    );

    // Delete removed spots in parallel.
    final savedIds = saved.map((item) => item.id).whereType<String>().toSet();
    await Future.wait([
      for (final removed in previous)
        if (removed.id != null && !savedIds.contains(removed.id))
          _withSessionGuard(
            () => _parkingSpotService.deleteParkingSpot(removed.id!),
          ),
    ]);

    await _withSessionGuard(
      () => _parkingSpotService.reorderParkingSpots(
        stopId: stopId,
        parkingSpots: saved,
      ),
    );
    return saved;
  }

  StopItem _normalizeStopDraft(StopItem stop, {required int sortOrder}) {
    return stop.copyWith(
      sortOrder: sortOrder,
      parkingSpots: _normalizeParkingSpots(stop.parkingSpots),
    );
  }

  List<ParkingSpot> _normalizeParkingSpots(List<ParkingSpot> parkingSpots) {
    return [
      for (var index = 0; index < parkingSpots.length; index += 1)
        parkingSpots[index].copyWith(sortOrder: index),
    ];
  }

  List<StopItem> _normalizeStops(List<StopItem> stops) {
    final orderedStops = sortStopsChronologically(stops);
    return [
      for (var index = 0; index < orderedStops.length; index += 1)
        orderedStops[index].copyWith(sortOrder: index),
    ];
  }

  List<StopItem> _normalizeStopsInCurrentOrder(List<StopItem> stops) {
    return [
      for (var index = 0; index < stops.length; index += 1)
        stops[index].copyWith(sortOrder: index),
    ];
  }

  _DayLocation? _findEditableDayLocation(String tripId, String dayId) {
    final tripIndex =
        _trips.indexWhere((trip) => trip.id == tripId && trip.canEdit);
    if (tripIndex == -1) {
      return null;
    }

    final trip = _trips[tripIndex];
    final dayIndex = trip.days.indexWhere((day) => day.id == dayId);
    if (dayIndex == -1) {
      return null;
    }

    return _DayLocation(
      tripIndex: tripIndex,
      dayIndex: dayIndex,
      trip: trip,
      day: trip.days[dayIndex],
    );
  }

  /// Commits a content mutation without losing an archive event that arrived
  /// while the mutation was awaiting its backend write.
  TripSummary? _commitTripUpdate(TripSummary candidate) {
    final index = _trips.indexWhere((trip) => trip.id == candidate.id);
    if (index == -1) return null;

    final current = _trips[index];
    final merged = candidate.copyWith(isArchived: current.isArchived);
    _trips[index] = merged;
    return merged;
  }

  TripSummary _replaceDayAt(TripSummary trip, int dayIndex, TripDay day) {
    final days = [...trip.days]..[dayIndex] = day;
    return trip.copyWith(days: days);
  }
}

class _DayLocation {
  const _DayLocation({
    required this.tripIndex,
    required this.dayIndex,
    required this.trip,
    required this.day,
  });

  final int tripIndex;
  final int dayIndex;
  final TripSummary trip;
  final TripDay day;
}
