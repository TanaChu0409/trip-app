import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/features/offline/offline_copy.dart';
import 'package:trip_planner_app/features/offline/offline_screen.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

const _trip = TripSummary(
  id: 'same-trip',
  title: '釜山散步',
  dateRange: '3/14',
  role: TripRole.owner,
  shareCode: 'must-not-save',
  days: [
    TripDay(
      id: 'first',
      label: '第一天',
      dateLabel: '03/14',
      subtitle: '',
      stops: [
        StopItem(
          title: '海雲台',
          timeLabel: '09:30',
          note: '先去買車票',
          mapUrl: 'https://example.test/maps',
          photos: [
            StopPhoto(storagePath: 'private/photo.jpg', url: 'signed-photo'),
          ],
        ),
      ],
    ),
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('persisted copies are versioned by account and omit private metadata',
      () async {
    final saved = OfflineCopies(await SharedPreferences.getInstance());
    final copy = OfflineCopy.fromTrip(_trip, DateTime.utc(2027, 3, 14, 1, 30));
    final json = jsonEncode(copy);
    for (final absent in [
      'signed-photo',
      'private/photo.jpg',
      'must-not-save',
      'permission'
    ]) {
      expect(json, isNot(contains(absent)));
    }

    await saved.save('account-a', copy);
    expect(saved.get('account-b', copy.id), isNull);
    expect(saved.list('account-b'), isEmpty);
    final restored = OfflineCopies(await SharedPreferences.getInstance())
        .get('account-a', copy.id)!;
    expect(restored.syncedAt, copy.syncedAt);
    expect(restored.days.single.stops.single.map, 'https://example.test/maps');
    await saved.save('account-b', copy);
    await saved.clear('account-a');
    expect(saved.list('account-a'), isEmpty);
    expect(saved.list('account-b'), hasLength(1));
    await saved.remove('account-b', copy.id);
    expect(saved.list('account-b'), isEmpty);
  });

  testWidgets('read-only copy shows day, time, note, link text and sync time',
      (tester) async {
    final copy = OfflineCopy.fromTrip(_trip, DateTime.utc(2027, 3, 14));
    await tester.pumpWidget(MaterialApp(
      home:
          Scaffold(body: ListView(children: [OfflineCopyDetails(copy: copy)])),
    ));
    expect(find.text('釜山散步'), findsOneWidget);
    expect(find.text('第一天 · 03/14'), findsOneWidget);
    expect(find.text('海雲台'), findsOneWidget);
    expect(find.text('09:30'), findsOneWidget);
    expect(find.text('先去買車票'), findsOneWidget);
    expect(find.text('地圖／地址：https://example.test/maps'), findsOneWidget);
    expect(find.text(offlineSyncLabel(copy.syncedAt)), findsOneWidget);
    expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .every((field) => field.readOnly),
        isTrue);
    expect(find.byType(Image), findsNothing);
  });
}
