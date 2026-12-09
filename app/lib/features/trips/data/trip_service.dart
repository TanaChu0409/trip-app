import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/features/trips/data/trip_invite_link.dart';
import 'package:trip_planner_app/features/trips/data/invite_member_result.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_member.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_photo_service.dart';

class TripService {
  TripService._();

  static final TripService instance = TripService._();

  Future<Map<String, dynamic>?> fetchItineraryExport(String tripId) async {
    final userId = _requireUserId();
    final response = await _client.rpc(
      'export_itinerary_v1',
      params: {'p_trip_id': tripId},
      get: true,
    );
    if (_client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    if (response == null) return null;
    if (response is! Map<String, dynamic>) {
      throw const FormatException('Invalid itinerary response');
    }
    return response;
  }

  Future<Map<String, dynamic>> importItinerary(
    String tripId,
    Map<String, dynamic> document, {
    required bool apply,
  }) async {
    final userId = _requireUserId();
    final response = await _client.rpc(
      'import_itinerary_v1',
      params: {
        'p_trip_id': tripId,
        'p_document': document,
        'p_apply': apply,
      },
    );
    if (_client.auth.currentUser?.id != userId) {
      throw StateError('Session changed');
    }
    if (response is! Map<String, dynamic>) {
      throw const FormatException('無法讀取匯入結果。');
    }
    return response;
  }

  Future<TripInviteLinkResult> inviteLinkRpc(
      String function, Map<String, dynamic> params) async {
    final response = await _client.rpc(function, params: params);
    if (response is! Map) {
      throw const FormatException('Invalid invitation response');
    }
    return TripInviteLinkResult.fromJson(Map<String, dynamic>.from(response));
  }

  SupabaseClient get _client => Supabase.instance.client;

  Future<List<TripSummary>> fetchTripsForCurrentUser({
    required bool isArchived,
  }) async {
    final userId = _requireUserId();
    final ownedRows = await _client
        .from('trips')
        .select(
            'id, title, start_date, end_date, share_code, color, custom_stop_colors, custom_color_names, is_archived')
        .eq('owner_id', userId)
        .eq('is_archived', isArchived)
        .order('start_date', ascending: false);

    final sharedAccessRows = await _client
        .from('shared_access')
        .select('trip_id, permission')
        .eq('user_id', userId);

    final permissionByTripId = <String, TripPermission>{
      for (final row in sharedAccessRows)
        row['trip_id'] as String:
            tripPermissionFromBackend(row['permission'] as String?),
    };

    final sharedTripIds = permissionByTripId.keys.toList(growable: false);

    final sharedRows = sharedTripIds.isEmpty
        ? const <dynamic>[]
        : await _client
            .from('trips')
            .select(
                'id, title, start_date, end_date, share_code, color, custom_stop_colors, custom_color_names, is_archived')
            .inFilter('id', sharedTripIds)
            .eq('is_archived', isArchived)
            .order('start_date', ascending: false);

    final ownedTrips =
        await _assembleTrips(rows: ownedRows, role: TripRole.owner);
    final sharedTrips = await _assembleTrips(
      rows: sharedRows,
      role: TripRole.guest,
      permissionByTripId: permissionByTripId,
    );

    return [...ownedTrips, ...sharedTrips];
  }

  Future<TripSummary> createTrip({
    required String title,
    required DateTime startDate,
    required DateTime endDate,
    String? color,
    Map<String, String> colorNames = const {},
  }) async {
    final userId = _requireUserId();
    final tripRow = await _client
        .from('trips')
        .insert({
          'title': title,
          'start_date': _toIsoDate(startDate),
          'end_date': _toIsoDate(endDate),
          'owner_id': userId,
          'color': color,
          'custom_color_names': colorNames,
        })
        .select(
            'id, title, start_date, end_date, share_code, color, custom_stop_colors, custom_color_names')
        .single();

    final tripId = tripRow['id'] as String;
    final dayRows = _buildDayRows(
      tripId: tripId,
      startDate: startDate,
      endDate: endDate,
    );

    if (dayRows.isNotEmpty) {
      await _client.from('days').insert(dayRows);
    }

    return (await fetchTripById(tripId, role: TripRole.owner))!;
  }

  Future<TripSummary?> fetchTripById(
    String tripId, {
    TripRole? role,
    TripPermission? permission,
  }) async {
    final rows = await _client
        .from('trips')
        .select(
            'id, title, start_date, end_date, share_code, owner_id, color, custom_stop_colors, custom_color_names, is_archived')
        .eq('id', tripId)
        .limit(1);

    if (rows.isEmpty) {
      return null;
    }

    final row = Map<String, dynamic>.from(rows.first);
    final resolvedRole = role ?? _resolveRole(row);
    final resolvedPermission = permission ??
        (resolvedRole == TripRole.guest
            ? await _fetchCurrentUserPermission(tripId)
            : null);
    final permissionMap = resolvedPermission == null
        ? <String, TripPermission>{}
        : {tripId: resolvedPermission};
    final trips = await _assembleTrips(
      rows: [row],
      role: resolvedRole,
      permissionByTripId: permissionMap,
    );
    return trips.isEmpty ? null : trips.first;
  }

  Future<TripPermission?> _fetchCurrentUserPermission(String tripId) async {
    final userId = _requireUserId();
    final rows = await _client
        .from('shared_access')
        .select('permission')
        .eq('trip_id', tripId)
        .eq('user_id', userId)
        .limit(1);
    if (rows.isEmpty) return null;
    return tripPermissionFromBackend(rows.first['permission'] as String?);
  }

  /// Invite a user to a trip by their email address (owner-only).
  Future<InviteMemberResult> inviteMemberByEmail(
    String tripId,
    String email,
    TripPermission permission,
  ) async {
    final response = await _client.rpc(
      'invite_member_by_email',
      params: {
        'p_trip_id': tripId,
        'p_email': email.trim().toLowerCase(),
        'p_permission': permission.name,
      },
    );
    if (response is! Map) {
      throw StateError(
        'Expected Map response from invite_member_by_email RPC, but received ${response.runtimeType}: $response',
      );
    }
    final payload = Map<String, dynamic>.from(response);
    final status = inviteMemberStatusFromBackend(payload['status'] as String?);
    return InviteMemberResult(status: status);
  }

  Future<bool> deleteOwnedTrip(String tripId) async {
    final userId = _requireUserId();
    final rows = await _client
        .from('trips')
        .delete()
        .eq('id', tripId)
        .eq('owner_id', userId)
        .select('id');
    return rows.isNotEmpty;
  }

  Future<bool> setOwnedTripArchived(String tripId, bool isArchived) async {
    final updated = await _client.rpc(
      'set_owned_trip_archived',
      params: {
        'p_trip_id': tripId,
        'p_is_archived': isArchived,
      },
    );
    return updated == true;
  }

  Future<bool> leaveSharedTrip(String tripId) async {
    final userId = _requireUserId();
    final rows = await _client
        .from('shared_access')
        .delete()
        .eq('trip_id', tripId)
        .eq('user_id', userId)
        .select('trip_id');
    return rows.isNotEmpty;
  }

  Future<void> updateTripDetails(
    String tripId, {
    required String title,
    required DateTime startDate,
    required DateTime endDate,
    required String? color,
    Map<String, String> colorNames = const {},
  }) async {
    await _client.rpc('update_trip_details', params: {
      'p_trip_id': tripId,
      'p_title': title.trim(),
      'p_start_date': _toIsoDate(startDate),
      'p_end_date': _toIsoDate(endDate),
      'p_color': color,
      'p_color_names': colorNames,
    });
  }

  Future<void> updateTripColor(String tripId, String? color,
      {Map<String, String> colorNames = const {}}) async {
    // Calls a SECURITY DEFINER RPC limited to colour and name metadata.
    // A direct table UPDATE is intentionally avoided: the previous
    // trips_editor_update_color RLS policy would have allowed editors to
    // overwrite any field (including owner_id), which the RPC prevents.
    await _client.rpc(
      'update_trip_color_with_names',
      params: {
        'p_trip_id': tripId,
        'p_color': color,
        'p_color_names': colorNames
      },
    );
  }

  Future<void> removeCustomStopColor(String tripId, String color) {
    return _client.rpc(
      'remove_trip_custom_stop_color',
      params: {'p_trip_id': tripId, 'p_color': color},
    );
  }

  /// Fetch all members (guests) for a trip, joined with their profiles.
  /// Only the trip owner can call this (enforced by RLS on shared_access).
  Future<List<TripMember>> fetchTripMembers(String tripId) async {
    final rows = await _client
        .from('shared_access')
        .select('id, user_id, permission, joined_at')
        .eq('trip_id', tripId);

    if (rows.isEmpty) {
      return const [];
    }

    final userIds = <String>{
      for (final row in rows) row['user_id'] as String,
    };

    final profileRows = await _client
        .from('profiles_public')
        .select('id, display_name, avatar_url')
        .inFilter('id', userIds.toList(growable: false));

    final profileByUserId = <String, Map<String, dynamic>>{
      for (final row in profileRows)
        (row['id'] as String): Map<String, dynamic>.from(row as Map),
    };

    return [
      for (final row in rows)
        _tripMemberFromSharedAccessRow(
          Map<String, dynamic>.from(row as Map),
          profileByUserId,
        ),
    ];
  }

  /// Update a member's permission. Only the trip owner may call this.
  Future<void> updateMemberPermission(
    String tripId,
    String userId,
    TripPermission permission,
  ) async {
    await _client
        .from('shared_access')
        .update({'permission': permission.name})
        .eq('trip_id', tripId)
        .eq('user_id', userId);
  }

  /// Remove a member from a trip. Only the trip owner may call this.
  Future<void> removeMember(String tripId, String userId) async {
    await _client
        .from('shared_access')
        .delete()
        .eq('trip_id', tripId)
        .eq('user_id', userId);
  }

  Future<List<TripSummary>> _assembleTrips({
    required List<dynamic> rows,
    required TripRole role,
    Map<String, TripPermission> permissionByTripId = const {},
  }) async {
    if (rows.isEmpty) {
      return const [];
    }

    final tripRows = rows
        .map((row) => Map<String, dynamic>.from(row as Map<String, dynamic>))
        .toList(growable: false);
    final tripIds =
        tripRows.map((row) => row['id'] as String).toList(growable: false);
    final dayRows = await _fetchDays(tripIds);
    final dayIds =
        dayRows.map((row) => row['id'] as String).toList(growable: false);
    final stopRows = await _fetchStops(dayIds);
    final stopIds =
        stopRows.map((row) => row['id'] as String).toList(growable: false);

    // Fetch parking spots and photos in parallel.
    final photoService = StopPhotoService.instance;
    final results = await Future.wait([
      _fetchParkingSpots(stopIds),
      photoService.fetchPhotoMapForStops(stopIds),
    ]);
    final parkingRows = results[0] as List<Map<String, dynamic>>;
    final photosByStopId = results[1] as Map<String, List<StopPhoto>>;

    final parkingByStopId = <String, List<ParkingSpot>>{};
    for (final row in parkingRows) {
      final stopId = row['stop_id'] as String;
      parkingByStopId
          .putIfAbsent(stopId, () => [])
          .add(ParkingSpot.fromJson(row));
    }

    final stopsByDayId = <String, List<StopItem>>{};
    for (final row in stopRows) {
      final dayId = row['day_id'] as String;
      final stopId = row['id'] as String;
      stopsByDayId.putIfAbsent(dayId, () => []).add(
            StopItem.fromJson(
              row,
              parkingSpots: parkingByStopId[stopId] ?? const [],
              photos: photosByStopId[stopId] ?? const [],
            ),
          );
    }

    final daysByTripId = <String, List<TripDay>>{};
    for (final row in dayRows) {
      final tripId = row['trip_id'] as String;
      final date = DateTime.parse(row['date'] as String);
      daysByTripId.putIfAbsent(tripId, () => []).add(
            TripDay(
              id: row['id'] as String,
              label: row['label'] as String? ?? '',
              dateLabel: '${date.month}/${date.day}',
              date: date,
              subtitle: row['subtitle'] as String? ?? '',
              stops: stopsByDayId[row['id'] as String] ?? const [],
            ),
          );
    }

    return tripRows
        .map(
          (row) => TripSummary(
            id: row['id'] as String,
            title: row['title'] as String? ?? '',
            startDate: DateTime.parse(row['start_date'] as String),
            endDate: DateTime.parse(row['end_date'] as String),
            dateRange: _formatRange(
              DateTime.parse(row['start_date'] as String),
              DateTime.parse(row['end_date'] as String),
            ),
            role: role,
            days: daysByTripId[row['id'] as String] ?? const [],
            shareCode: row['share_code'] as String?,
            color: row['color'] as String?,
            customStopColors: _stringList(row['custom_stop_colors']),
            customColorNames: parseCustomColorNames(row['custom_color_names']),
            permission: permissionByTripId[row['id'] as String],
            isArchived: row['is_archived'] as bool? ?? false,
          ),
        )
        .toList(growable: false);
  }

  List<String> _stringList(Object? value) => value is List
      ? value.whereType<String>().toList(growable: false)
      : const [];

  Future<List<Map<String, dynamic>>> _fetchDays(List<String> tripIds) async {
    if (tripIds.isEmpty) {
      return const [];
    }

    final rows = await _client
        .from('days')
        .select('id, trip_id, date, label, subtitle, sort_order')
        .inFilter('trip_id', tripIds)
        .order('sort_order', ascending: true);
    // The database already returns rows sorted by sort_order; no local
    // re-sort is needed.
    final result = rows
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    return List<Map<String, dynamic>>.unmodifiable(result);
  }

  Future<List<Map<String, dynamic>>> _fetchStops(List<String> dayIds) async {
    if (dayIds.isEmpty) {
      return const [];
    }

    const legacyColumns =
        'id, day_id, time, title, note, badge, map_url, color, is_highlight, sort_order';
    Future<List<Map<String, dynamic>>> query(String columns) async => _client
        .from('stops')
        .select(columns)
        .inFilter('day_id', dayIds)
        .order('sort_order');

    List<Map<String, dynamic>> rows;
    try {
      rows = await query('$legacyColumns, reservation, transition');
    } on PostgrestException catch (error) {
      // The Pages and database workflows run independently. Keep existing
      // trips readable while the additive reservation migration rolls out.
      if (error.code != '42703' && error.code != 'PGRST204') rethrow;
      try {
        rows = await query('$legacyColumns, reservation');
      } on PostgrestException catch (reservationError) {
        if (reservationError.code != '42703' &&
            reservationError.code != 'PGRST204') {
          rethrow;
        }
        rows = await query(legacyColumns);
      }
    }
    final result = rows
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: true);
    result.sort((left, right) {
      final dayComparison =
          (left['day_id'] as String).compareTo(right['day_id'] as String);
      if (dayComparison != 0) {
        return dayComparison;
      }

      final leftSortOrder = left['sort_order'] as int? ?? 0;
      final rightSortOrder = right['sort_order'] as int? ?? 0;
      return leftSortOrder.compareTo(rightSortOrder);
    });
    return List<Map<String, dynamic>>.unmodifiable(result);
  }

  Future<List<Map<String, dynamic>>> _fetchParkingSpots(
      List<String> stopIds) async {
    if (stopIds.isEmpty) {
      return const [];
    }

    final rows = await _client
        .from('parking_spots')
        .select('id, stop_id, name, map_url, sort_order')
        .inFilter('stop_id', stopIds)
        .order('sort_order');
    return rows
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  List<Map<String, dynamic>> _buildDayRows({
    required String tripId,
    required DateTime startDate,
    required DateTime endDate,
  }) {
    final rows = <Map<String, dynamic>>[];
    var current = DateTime.utc(startDate.year, startDate.month, startDate.day);
    final last = DateTime.utc(endDate.year, endDate.month, endDate.day);
    var index = 0;

    while (!current.isAfter(last)) {
      index += 1;
      rows.add({
        'trip_id': tripId,
        'date': _toIsoDate(current),
        'label': '第${_toChineseNumber(index)}天',
        'subtitle': index == 1 ? '從這一天開始安排行程。' : '這一天的詳細行程尚未建立。',
        'sort_order': index - 1,
      });
      current = DateTime.utc(current.year, current.month, current.day + 1);
    }

    return rows;
  }

  TripRole _resolveRole(Map<String, dynamic> row) {
    final userId = _requireUserId();
    return row['owner_id'] == userId ? TripRole.owner : TripRole.guest;
  }

  String _requireUserId() {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('User must be signed in.');
    }
    return userId;
  }

  String _toIsoDate(DateTime value) {
    final normalized = DateTime(value.year, value.month, value.day);
    return normalized.toIso8601String().split('T').first;
  }

  String _formatRange(DateTime startDate, DateTime endDate) {
    String format(DateTime value) {
      final month = value.month.toString().padLeft(2, '0');
      final day = value.day.toString().padLeft(2, '0');
      return '${value.year}/$month/$day';
    }

    return '${format(startDate)} - ${format(endDate)}';
  }

  String _toChineseNumber(int value) {
    const labels = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十'];
    if (value >= 0 && value < labels.length) {
      return labels[value];
    }
    return value.toString();
  }

  TripMember _tripMemberFromSharedAccessRow(
    Map<String, dynamic> row,
    Map<String, Map<String, dynamic>> profileByUserId,
  ) {
    row['profiles'] =
        profileByUserId[row['user_id'] as String] ?? const <String, dynamic>{};
    return TripMember.fromJson(row);
  }
}
