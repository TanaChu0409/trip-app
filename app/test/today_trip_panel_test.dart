import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/presentation/widgets/today_trip_panel.dart';
import 'package:url_launcher/url_launcher.dart';

TripSummary _trip(
  String id,
  List<StopItem> stops, {
  DateTime? date,
  TripRole role = TripRole.owner,
}) {
  return TripSummary(
    id: id,
    title: '旅程 $id',
    dateRange: '',
    role: role,
    days: [
      TripDay(
        id: 'day-$id',
        label: '',
        dateLabel: '',
        subtitle: '',
        date: date ?? DateTime(2027, 3, 14),
        stops: stops,
      ),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('today lists reservations separately from the next stop',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TodayTripPanel(
      trips: [
        _trip('A', const [
          StopItem(title: '市集', timeLabel: '10:30'),
          StopItem(
              title: '晚餐', reservation: StopReservation(localTime: '18:00')),
          StopItem(
              title: '車站', reservation: StopReservation(localTime: '12:34')),
        ])
      ],
      now: () => DateTime(2027, 3, 14, 10),
      onOpenDay: (_, __) {},
    ))));
    await tester.pumpAndSettle();

    expect(find.text('10:30 · 市集'), findsOneWidget);
    expect(find.text('今日需準時'), findsOneWidget);
    final train = find.text('12:34 · 車站');
    final dinner = find.text('18:00 · 晚餐');
    expect(tester.getTopLeft(train).dy, lessThan(tester.getTopLeft(dinner).dy));
  });

  testWidgets('map opens with one tap and overlapping shared trips switch', (
    tester,
  ) async {
    Uri? opened;
    String? requestedDay;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayTripPanel(
            now: () => DateTime(2027, 3, 14, 10),
            trips: [
              _trip('A', const [
                StopItem(
                  title: '車站',
                  timeLabel: '10:30',
                  mapUrl: 'https://maps.app.goo.gl/sample',
                ),
              ]),
              _trip(
                  'B',
                  const [
                    StopItem(title: '博物館', timeLabel: '11:00'),
                  ],
                  role: TripRole.guest),
            ],
            onOpenDay: (id, dayId) => requestedDay = '$id/$dayId',
            openMap: (uri, {mode = LaunchMode.platformDefault}) async {
              opened = uri;
              expect(mode, LaunchMode.externalApplication);
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('10:30 · 車站'), findsOneWidget);
    await tester.tap(find.text('開啟下一站地圖'));
    await tester.pumpAndSettle();
    expect(opened, Uri.parse('https://maps.app.goo.gl/sample'));

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旅程 B').last);
    await tester.pumpAndSettle();
    expect(find.text('11:00 · 博物館'), findsOneWidget);
    expect(find.text('這一站沒有可開啟的地圖連結。'), findsOneWidget);
    expect(find.text('開啟下一站地圖'), findsNothing);
    await tester.tap(find.text('查看今日行程'));
    expect(requestedDay, 'B/day-B');
  });

  testWidgets('empty schedule falls back to explanation and untimed list', (
    tester,
  ) async {
    Future<void> show(List<TripSummary> trips) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodayTripPanel(
              trips: trips,
              now: () => DateTime(2027, 3, 14, 10),
              onOpenDay: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show([]);
    expect(find.text('今天沒有進行中的旅程。'), findsOneWidget);
    await show([_trip('A', const [])]);
    expect(find.text('今天還沒有安排景點。'), findsOneWidget);
    await show([
      _trip('A', const [
        StopItem(title: '自由行', mapUrl: 'https://maps.app.goo.gl/sample'),
      ]),
    ]);
    expect(find.text('未排時間 · 自由行'), findsOneWidget);
    expect(find.text('開啟下一站地圖'), findsNothing);
  });

  testWidgets('sets a zone for a future trip and shows the trip local day', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'today_trip_time_zone.v1.A': 'Asia/Taipei',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayTripPanel(
            now: () => DateTime.utc(2027, 3, 13, 15, 10),
            trips: [
              _trip(
                  'A',
                  const [
                    StopItem(title: '抵達飯店', timeLabel: '00:30'),
                  ],
                  date: DateTime(2027, 3, 14)),
            ],
            onOpenDay: (_, __) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('今天沒有進行中的旅程。'), findsOneWidget);

    await tester.tap(find.byTooltip('設定旅程時區'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Seoul');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asia/Seoul'));
    await tester.pumpAndSettle();

    expect(find.text('2027/03/14 · Asia/Seoul'), findsOneWidget);
    expect(find.text('00:30 · 抵達飯店'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('today_trip_time_zone.v1.A'), 'Asia/Seoul');
  });
}
