import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/stop_transition_gap.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/day_tab.dart';
import 'package:trip_planner_app/features/trips/data/models/stop_transition.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

const _museum = StopItem(
  id: 'museum',
  title: '博物館',
  transition: StopTransition(endTime: '12:10', travelMinutes: 30),
);
const _train = StopItem(
  id: 'train',
  title: '車站',
  timeLabel: '12:50',
  reservation: StopReservation(localTime: '12:34'),
);

TripDay _day(List<StopItem> stops) =>
    TripDay(id: 'day', label: '', dateLabel: '', subtitle: '', stops: stops);

void main() {
  test(
    'reservation takes priority over arrival; exact and ample times fit',
    () {
      expect(transitionShortfallMinutes(_day([_museum, _train]), 0), 6);
      for (final time in ['12:40', '12:50']) {
        final next = StopItem(title: '車站', timeLabel: time);
        expect(transitionShortfallMinutes(_day([_museum, next]), 0), isNull);
      }
      const next = StopItem(title: '車站', timeLabel: '12:39');
      expect(transitionShortfallMinutes(_day([_museum, next]), 0), 1);
    },
  );

  test('does not skip unknown stops, reach into other days, or infer time', () {
    const middle = StopItem(title: '未排時間');
    expect(
      transitionShortfallMinutes(_day([_museum, middle, _train]), 0),
      isNull,
    );
    expect(transitionShortfallMinutes(_day([_museum]), 0), isNull);
    expect(transitionShortfallMinutes(_day([_train]), -1), isNull);
    expect(transitionShortfallMinutes(_day([_train, _museum]), 0), isNull);
    const missing = StopItem(
      title: 'Missing travel',
      transition: StopTransition(endTime: '09:50'),
    );
    expect(transitionShortfallMinutes(_day([missing, _train]), 0), isNull);
  });

  test('time and zero-minute estimates survive JSON and reordering', () {
    const data = StopItem(
      title: '地點',
      transition: StopTransition(endTime: '00:00', travelMinutes: 0),
    );
    final row = data.copyWith(sortOrder: 3).toCacheJson();
    final stop = StopItem.fromCacheJson(row);
    expect(stop.transition?.endTime, '00:00');
    expect(stop.transition?.travelMinutes, 0);
    expect(stop.sortOrder, 3);
    expect(StopItem.fromJson({'title': '舊地點'}).transition, isNull);
    expect(
      StopTransition.fromJson({'end_time': '24:00', 'travel_minutes': -1}),
      isNull,
    );
  });

  testWidgets(
    'the day shows the warning for the displayed pair, not after reorder',
    (tester) async {
      Future<void> render(TripDay day) => tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: DayTab(
                  tripId: 'trip',
                  day: day,
                  tripColor: null,
                  isReadOnly: true,
                  isActive: true,
                  onAddButtonVisibilityChanged: (_) {},
                ),
              ),
            ),
          );

      await render(_day([_museum, _train]));
      expect(find.text('預計結束：12:10'), findsOneWidget);
      expect(find.text('到 車站 的時間少了 6 分鐘'), findsOneWidget);
      await render(_day([_train, _museum]));
      expect(find.textContaining('時間少了'), findsNothing);
    },
  );
}
