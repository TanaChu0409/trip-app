import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

/// Read-only projection. Never persist image URLs, member data, permissions,
/// invitation details, booking URLs or any credentials in an offline copy.
class OfflineCopy {
  const OfflineCopy({
    required this.id,
    required this.title,
    required this.syncedAt,
    required this.days,
  });

  factory OfflineCopy.fromTrip(TripSummary trip, DateTime syncedAt) {
    return OfflineCopy(
      id: trip.id,
      title: trip.title,
      syncedAt: syncedAt.toUtc(),
      days: [
        for (final day in trip.days)
          OfflineDay(
            label: day.label,
            date: day.dateLabel,
            stops: [
              for (final stop in day.stops)
                OfflineStop(
                  title: stop.title,
                  time: stop.timeLabel,
                  note: stop.note,
                  map: stop.mapUrl,
                  reservationTime: stop.reservation?.localTime,
                  meeting: stop.reservation?.meeting,
                  address: stop.reservation?.address,
                ),
            ],
          ),
      ],
    );
  }

  factory OfflineCopy.fromJson(Map<String, dynamic> json) {
    return OfflineCopy(
      id: json['id'] as String,
      title: json['title'] as String,
      syncedAt: DateTime.parse(json['syncedAt'] as String),
      days: (json['days'] as List)
          .map((day) => OfflineDay.fromJson(day as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final String id;
  final String title;
  final DateTime syncedAt;
  final List<OfflineDay> days;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'syncedAt': syncedAt.toIso8601String(),
        'days': days.map((day) => day.toJson()).toList(),
      };
}

class OfflineDay {
  const OfflineDay(
      {required this.label, required this.date, required this.stops});
  factory OfflineDay.fromJson(Map<String, dynamic> json) => OfflineDay(
        label: json['label'] as String,
        date: json['date'] as String,
        stops: (json['stops'] as List)
            .map((stop) => OfflineStop.fromJson(stop as Map<String, dynamic>))
            .toList(growable: false),
      );

  final String label;
  final String date;
  final List<OfflineStop> stops;

  Map<String, dynamic> toJson() => {
        'label': label,
        'date': date,
        'stops': stops.map((stop) => stop.toJson()).toList(),
      };
}

class OfflineStop {
  const OfflineStop({
    required this.title,
    this.time,
    this.note,
    this.map,
    this.reservationTime,
    this.meeting,
    this.address,
  });
  factory OfflineStop.fromJson(Map<String, dynamic> json) => OfflineStop(
        title: json['title'] as String,
        time: json['time'] as String?,
        note: json['note'] as String?,
        map: json['map'] as String?,
        reservationTime: _readText(json['reservationTime']),
        meeting: _readText(json['meeting']),
        address: _readText(json['address']),
      );

  final String title;
  final String? time;
  final String? note;
  final String? map;
  final String? reservationTime;
  final String? meeting;
  final String? address;

  static String? _readText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  Map<String, dynamic> toJson() => {
        'title': title,
        'time': time,
        'note': note,
        'map': map,
        if (reservationTime != null) 'reservationTime': reservationTime,
        if (meeting != null) 'meeting': meeting,
        if (address != null) 'address': address,
      };
}

class OfflineCopies {
  const OfflineCopies(this.preferences);

  final SharedPreferences preferences;

  String _prefix(String userId) =>
      'offline_trip_v1:${Uri.encodeComponent(userId)}:';
  String _key(String userId, String tripId) =>
      '${_prefix(userId)}${Uri.encodeComponent(tripId)}';

  OfflineCopy? get(String userId, String tripId) =>
      _decode(preferences.getString(_key(userId, tripId)));

  List<OfflineCopy> list(String userId) {
    final copies = [
      for (final key
          in preferences.getKeys().where((k) => k.startsWith(_prefix(userId))))
        if (_decode(preferences.getString(key)) case final copy?) copy,
    ];
    return copies..sort((a, b) => b.syncedAt.compareTo(a.syncedAt));
  }

  Future<void> save(String userId, OfflineCopy copy) async {
    if (userId.isEmpty ||
        !await preferences.setString(_key(userId, copy.id), jsonEncode(copy))) {
      throw StateError('無法儲存離線副本。');
    }
  }

  Future<void> remove(String userId, String tripId) async {
    if (!await preferences.remove(_key(userId, tripId))) {
      throw StateError('無法移除離線副本。');
    }
  }

  Future<void> clear(String userId) async {
    for (final key
        in preferences.getKeys().where((k) => k.startsWith(_prefix(userId)))) {
      await preferences.remove(key);
    }
  }

  OfflineCopy? _decode(String? value) {
    if (value == null) return null;
    try {
      return OfflineCopy.fromJson(jsonDecode(value) as Map<String, dynamic>);
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }
}
