import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

class TodayTrip {
  const TodayTrip({
    required this.trip,
    required this.localNow,
    required this.day,
    required this.nextStop,
  });

  final TripSummary trip;
  final DateTime localNow;
  final TripDay? day;
  final StopItem? nextStop;
}

class TripLocalTime {
  static final _locations = _loadLocations();

  static Map<String, tz.Location> _loadLocations() {
    tzdata.initializeTimeZones();
    return tz.timeZoneDatabase.locations;
  }

  static final zoneNames = _locations.keys.toList(growable: false)..sort();

  static bool isKnownZone(String? zone) =>
      zone != null && _locations.containsKey(zone);

  static DateTime at(DateTime instant, String? zone) {
    if (zone == null) return instant.toLocal();
    final location = _locations[zone];
    return location == null
        ? instant.toLocal()
        : tz.TZDateTime.from(instant, location);
  }
}

List<TodayTrip> findTodayTrips({
  required Iterable<TripSummary> trips,
  required DateTime now,
  required String? Function(TripSummary) zoneForTrip,
}) {
  final result = <TodayTrip>[];
  for (final trip in trips) {
    if (trip.isArchived) continue;
    final localNow = TripLocalTime.at(now, zoneForTrip(trip));
    final today = _dateKey(localNow);
    final start = trip.resolvedStartDate;
    final end = trip.resolvedEndDate;
    if ((start != null && today < _dateKey(start)) ||
        (end != null && today > _dateKey(end))) {
      continue;
    }

    TripDay? todayDay;
    for (final day in trip.days) {
      if (day.date != null && _dateKey(day.date!) == today) {
        todayDay = day;
        break;
      }
    }
    if (todayDay == null && (start == null || end == null)) continue;

    StopItem? nextStop;
    final minuteNow = localNow.hour * 60 + localNow.minute;
    for (final stop in sortStopsChronologically(todayDay?.stops ?? const [])) {
      final stopMinute = scheduledStopMinute(stop);
      if (stopMinute != null &&
          stopMinute >= minuteNow &&
          stopMinute < 24 * 60) {
        nextStop = stop;
        break;
      }
    }
    result.add(
      TodayTrip(
        trip: trip,
        localNow: localNow,
        day: todayDay,
        nextStop: nextStop,
      ),
    );
  }
  return result;
}

final _clockTime = RegExp(r'^(?:[01]?[0-9]|2[0-3]):[0-5][0-9]$');

int? scheduledStopMinute(StopItem stop) {
  final label = stop.timeLabel;
  if (label == null || !_clockTime.hasMatch(label)) return null;
  return parseTimeLabelToMinutes(label);
}

/// Only link to a supplied web URL. Do not invent a location or launch custom
/// schemes from itinerary data.
Uri? nextStopMapUri(StopItem? stop) {
  final uri = Uri.tryParse(stop?.mapUrl?.trim() ?? '');
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

int _dateKey(DateTime value) =>
    value.year * 10000 + value.month * 100 + value.day;
