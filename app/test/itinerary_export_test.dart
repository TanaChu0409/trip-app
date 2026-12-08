import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trips/data/models/itinerary_export.dart';

void main() {
  const id = 'b2000000-0000-0000-0000-000000000001';
  final payload = <String, dynamic>{
    'format': 'trip-app.itinerary',
    'version': 1,
    'trip_id': id,
    'revision': 'sha256:${'a' * 64}',
    'trip_title': '釜山旅遊',
    'days': [
      {
        'date': '2027-03-14',
        'stops': [
          {'title': '海邊', 'time': null, 'note': '搭車\n步行'},
        ],
      },
      {'date': '2027-03-15', 'stops': []},
    ],
  };

  test('encodes UTF-8 JSON with Unicode, multiline notes and null time', () {
    final export = ItineraryExport.fromJson(payload, tripId: id);
    expect(export.fileName, 'trip-$id.json');
    final json = utf8.decode(export.bytes);
    expect(json, contains('釜山旅遊'));
    expect(jsonDecode(json), payload);
  });

  test('rejects an unexpected trip, unsupported version or missing revision',
      () {
    for (final changes in [
      {'trip_id': 'other'},
      {'version': 2},
      {'revision': null},
    ]) {
      expect(
        () => ItineraryExport.fromJson({...payload, ...changes}, tripId: id),
        throwsFormatException,
      );
    }
  });
}
