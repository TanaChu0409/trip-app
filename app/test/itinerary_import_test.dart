import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trips/data/models/itinerary_import.dart';

void main() {
  const tripId = '11111111-1111-1111-1111-111111111111';

  test('reads a UTF-8 v1 document with fictional names', () {
    final parsed = decodeItineraryImport(utf8.encode(itinerarySample), tripId);
    expect(parsed['trip_title'], '虛構的港口散步');
    expect(parsed['days'], hasLength(2));
  });

  test('rejects wrong-trip, malformed, unsupported and oversized files', () {
    for (final input in [
      utf8.encode(itinerarySample.replaceFirst(tripId, 'other')),
      utf8.encode(itinerarySample.replaceFirst('"version": 1', '"version": 2')),
      utf8.encode('{garbage}'),
      utf8.encode('[]'),
      [0xff],
      List<int>.filled(itineraryImportMaxBytes + 1, 32),
    ]) {
      expect(() => decodeItineraryImport(input, tripId), throwsFormatException);
    }
  });

  test('distinguishes creation, moving across days, and reorder', () {
    const old = {'day_id': 'A', 'position': 1};
    const sameDay = {'day_id': 'A', 'position': 2};
    const movedDay = {'day_id': 'B', 'position': 1};
    expect(const ItineraryImportChange(null, sameDay).isNew, isTrue);
    expect(const ItineraryImportChange(old, sameDay).reordered, isTrue);
    expect(const ItineraryImportChange(old, sameDay).moved, isFalse);
    expect(const ItineraryImportChange(old, movedDay).moved, isTrue);
  });
}
