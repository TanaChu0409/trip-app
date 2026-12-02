import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

class StopService {
  StopService._();

  static final StopService instance = StopService._();

  SupabaseClient get _client => Supabase.instance.client;

  Future<StopItem> createStop({
    required String dayId,
    required StopItem stop,
    Map<String, String> colorNames = const {},
  }) async {
    final data = await _client.rpc(
      'create_stop_with_color_names',
      params: {
        'p_day_id': dayId,
        'p_stop': stop.toJson(),
        'p_color_names': colorNames
      },
    ).single();

    return StopItem.fromJson(Map<String, dynamic>.from(data));
  }

  Future<StopItem> updateStop(StopItem stop,
      {Map<String, String> colorNames = const {}}) async {
    final stopId = stop.id;
    if (stopId == null || stopId.isEmpty) {
      throw ArgumentError('Stop id is required for update.');
    }

    final data = await _client.rpc(
      'update_stop_with_color_names',
      params: {
        'p_stop_id': stopId,
        'p_stop': stop.toJson(),
        'p_color_names': colorNames,
      },
    ).single();

    return StopItem.fromJson(Map<String, dynamic>.from(data));
  }

  Future<StopItem> moveStop({
    required String stopId,
    required String fromDayId,
    required String toDayId,
    required StopItem stop,
    int? restoreSortOrder,
    Map<String, String> colorNames = const {},
  }) async {
    final data = await _client.rpc('move_stop_to_day', params: {
      'p_stop_id': stopId,
      'p_from_day_id': fromDayId,
      'p_to_day_id': toDayId,
      'p_stop': stop.toJson(),
      'p_color_names': colorNames,
      'p_restore_sort_order': restoreSortOrder,
    }).single();
    return StopItem.fromJson(Map<String, dynamic>.from(data));
  }

  Future<void> reorderStops({
    required String dayId,
    required List<StopItem> stops,
  }) async {
    await Future.wait([
      for (final stop in stops)
        if (stop.id != null)
          _client
              .from('stops')
              .update({'sort_order': stop.sortOrder})
              .eq('day_id', dayId)
              .eq('id', stop.id!),
    ]);
  }

  Future<void> deleteStop(String stopId) {
    return _client.from('stops').delete().eq('id', stopId);
  }
}
