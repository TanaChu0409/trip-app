import 'package:trip_planner_app/features/trips/data/models/stop_transition.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

/// Only look at consecutive stops in the current day's displayed order.
/// Never infer a date rollover, a route, or unknown timing.
int? transitionShortfallMinutes(TripDay day, int stopIndex) {
  if (stopIndex < 0 || stopIndex + 1 >= day.stops.length) return null;

  final stop = day.stops[stopIndex];
  final next = day.stops[stopIndex + 1];
  final end = StopTransition.dayMinute(stop.transition?.endTime);
  final travel = stop.transition?.travelMinutes;
  final deadline = StopTransition.dayMinute(
    next.reservation?.localTime ?? next.timeLabel,
  );
  if (end == null || travel == null || deadline == null) return null;

  final shortfall = end + travel - deadline;
  return shortfall > 0 ? shortfall : null;
}
