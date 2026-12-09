import 'package:supabase_flutter/supabase_flutter.dart';

class StopCandidate {
  const StopCandidate({required this.id, required this.title, this.mapUrl});

  factory StopCandidate.fromJson(Map<String, dynamic> json) => StopCandidate(
    id: json['id'] as String,
    title: json['title'] as String,
    mapUrl: json['map_url'] as String?,
  );

  final String id;
  final String title;
  final String? mapUrl;

  static String? validateMapUrl(String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (text.length > 2048 ||
        RegExp(r'[\s\\]').hasMatch(text) ||
        uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.authority.contains('@')) {
      return '請輸入有效的 http 或 https 網址';
    }
    return null;
  }
}

abstract interface class StopCandidateRepository {
  Future<List<StopCandidate>> load(String tripId);
  Future<StopCandidate> add(String tripId, String title, String? mapUrl);
  Future<void> schedule(String tripId, String candidateId, String dayId);
}

class StopCandidateService implements StopCandidateRepository {
  const StopCandidateService();

  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<List<StopCandidate>> load(String tripId) async {
    final rows = await _client
        .from('trip_stop_candidates')
        .select('id, title, map_url')
        .eq('trip_id', tripId)
        .order('created_at', ascending: true)
        .order('id', ascending: true);
    return rows.map(StopCandidate.fromJson).toList(growable: false);
  }

  @override
  Future<StopCandidate> add(String tripId, String title, String? mapUrl) async {
    final row = await _client
        .from('trip_stop_candidates')
        .insert({'trip_id': tripId, 'title': title, 'map_url': mapUrl})
        .select('id, title, map_url')
        .single();
    return StopCandidate.fromJson(row);
  }

  @override
  Future<void> schedule(String tripId, String candidateId, String dayId) async {
    await _client.rpc(
      'schedule_trip_stop_candidate',
      params: {
        'p_trip_id': tripId,
        'p_candidate_id': candidateId,
        'p_day_id': dayId,
      },
    );
  }
}
