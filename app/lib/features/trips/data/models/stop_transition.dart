/// A manually planned departure and duration to the next stop on this day.
class StopTransition {
  const StopTransition({this.endTime, this.travelMinutes});

  final String? endTime;
  final int? travelMinutes;

  static const maxTravelMinutes = 1439;
  static final _clock = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');

  static int? dayMinute(String? time) {
    if (time == null || !_clock.hasMatch(time)) return null;
    return int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3));
  }

  static StopTransition? fromJson(Object? json) {
    if (json is! Map) return null;
    final end = json['end_time'];
    final travel = json['travel_minutes'];
    final minutes = travel is int && travel >= 0 && travel <= maxTravelMinutes
        ? travel
        : null;
    final time = end is String && dayMinute(end) != null ? end : null;
    return time == null && minutes == null
        ? null
        : StopTransition(endTime: time, travelMinutes: minutes);
  }

  Map<String, dynamic> toJson() => {
        if (endTime != null) 'end_time': endTime,
        if (travelMinutes != null) 'travel_minutes': travelMinutes,
      };
}
