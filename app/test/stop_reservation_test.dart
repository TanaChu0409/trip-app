import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/stop_card.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

void main() {
  test('reservation round-trips without changing arrival time or older data',
      () {
    const stop = StopItem(
      title: '車站',
      timeLabel: '09:45',
      reservation: StopReservation(
        localTime: '10:00',
        meeting: '北門',
        url: 'https://example.test/booking',
      ),
    );
    final reordered = stop.copyWith(sortOrder: 2);
    final loaded = StopItem.fromCacheJson(reordered.toCacheJson());
    expect(loaded.toJson(), reordered.toJson());
    expect(loaded.timeLabel, '09:45');
    expect(loaded.reservation?.localTime, '10:00');
    expect(StopItem.fromJson({'title': '彈性景點'}).reservation, isNull);
    expect(StopReservation.fromJson({'local_time': '24:00'}), isNull);
  });

  test('booking links accept real web URLs only', () {
    expect(StopReservation.webUri('https://example.test/path')?.host,
        'example.test');
    for (final url in [
      '',
      'https://',
      'https://user@example.test',
      '//example.test',
      'javascript:alert(1)',
      'file:///etc/passwd',
    ]) {
      expect(StopReservation.webUri(url), isNull, reason: url);
    }
  });

  testWidgets('read-only trip displays permitted reservation details', (
    tester,
  ) async {
    Future<void> show(StopItem stop) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: StopCard(stop: stop, tripColor: null, isReadOnly: true),
          ),
        ));

    await show(const StopItem(
      title: '車站',
      reservation: StopReservation(
        localTime: '10:00',
        meeting: '北門',
        url: 'https://example.test/booking',
      ),
    ));
    expect(find.text('需準時 · 10:00（當地時間）'), findsOneWidget);
    expect(find.text('集合：北門'), findsOneWidget);
    expect(find.text('開啟訂位連結'), findsOneWidget);

    await show(const StopItem(
      title: '車站',
      reservation: StopReservation(localTime: '10:00'),
    ));
    expect(find.text('需準時 · 10:00（當地時間）'), findsOneWidget);
    expect(find.textContaining('集合：'), findsNothing);
    expect(find.text('開啟訂位連結'), findsNothing);

    await show(const StopItem(title: '舊景點'));
    expect(find.textContaining('需準時'), findsNothing);
  });
}
