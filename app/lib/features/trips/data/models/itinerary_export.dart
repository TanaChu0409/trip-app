import 'dart:convert';
import 'dart:typed_data';

class ItineraryExport {
  ItineraryExport.fromJson(
    Map<String, dynamic> payload, {
    required String tripId,
  })  : fileName = 'trip-$tripId.json',
        bytes = Uint8List.fromList(
          utf8.encode(
              '${const JsonEncoder.withIndent('  ').convert(payload)}\n'),
        ) {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(tripId) ||
        payload['format'] != 'trip-app.itinerary' ||
        payload['version'] != 1 ||
        payload['trip_id'] != tripId ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch('${payload['revision']}') ||
        payload['days'] is! List) {
      throw const FormatException('Invalid itinerary export');
    }
  }

  final String fileName;
  final Uint8List bytes;
}
