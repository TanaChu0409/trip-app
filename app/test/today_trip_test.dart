import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/presentation/today_trip.dart';

TripSummary _trip({
  required String id,
  required List<TripDay> days,
  DateTime? start,
  DateTime? end,
  bool archived = false,
}) => TripSummary(
  id: id,
  title: id,
  dateRange: '',
  role: TripRole.owner,
  days: days,
  startDate: start,
  endDate: end,
  isArchived: archived,
);

TripDay _day(int day, List<StopItem> stops) => TripDay(
  id: 'day-$day',
  label: '',
  dateLabel: '',
  subtitle: '',
  date: DateTime.utc(2027, 3, day),
  stops: stops,
);

void main() {
  test(
    'uses each trip local calendar date across midnight and excludes archived',
    () {
      final korea = _trip(
        id: 'korea',
        days: [
          _day(13, [const StopItem(title: '13th', timeLabel: '23:59')]),
          _day(14, [const StopItem(title: '14th', timeLabel: '00:30')]),
        ],
      );
      final taiwan = _trip(
        id: 'taiwan',
        days: [
          _day(13, [const StopItem(title: 'Taiwan 13th', timeLabel: '23:59')]),
        ],
      );
      final archived = _trip(
        id: 'archived',
        archived: true,
        days: [_day(13, [])],
      );
      final later = _trip(id: 'later', days: [_day(15, [])]);
      final today = findTodayTrips(
        trips: [korea, taiwan, archived, later],
        now: DateTime.utc(2027, 3, 13, 15, 15),
        zoneForTrip: (trip) =>
            trip.id == 'korea' ? 'Asia/Seoul' : 'Asia/Taipei',
      );
      expect(today.map((value) => value.day?.id), ['day-14', 'day-13']);
      expect(today.map((value) => value.nextStop?.title), [
        '14th',
        'Taiwan 13th',
      ]);
      expect(today.first.localNow.hour, 0);
      expect(today.last.localNow.hour, 23);
    },
  );

  test('selects the first valid future time with stable tie order', () {
    final trip = _trip(
      id: 'trip',
      days: [
        _day(14, const [
          StopItem(title: 'Later', timeLabel: '12:00'),
          StopItem(title: 'Untimed'),
          StopItem(title: 'Past', timeLabel: '09:59'),
          StopItem(title: 'Invalid minute', timeLabel: '09:60'),
          StopItem(
            title: 'Second at current minute',
            timeLabel: '10:00',
            sortOrder: 2,
          ),
          StopItem(
            title: 'First at current minute',
            timeLabel: '10:00',
            sortOrder: 1,
          ),
        ]),
      ],
    );
    final result = findTodayTrips(
      trips: [trip],
      now: DateTime.utc(2027, 3, 14, 2, 0, 45),
      zoneForTrip: (_) => 'Asia/Taipei',
    ).single;
    expect(result.nextStop?.title, 'First at current minute');
  });

  test('does not promote tomorrow, untimed stops or absent days', () {
    final today = _trip(
      id: 'trip',
      days: [
        _day(14, const [
          StopItem(title: 'Past', timeLabel: '08:00'),
          StopItem(title: 'Untimed', mapUrl: 'https://maps.example/place'),
        ]),
        _day(15, const [StopItem(title: 'Tomorrow', timeLabel: '09:00')]),
      ],
    );
    final empty = _trip(
      id: 'empty',
      days: [],
      start: DateTime.utc(2027, 3, 14),
      end: DateTime.utc(2027, 3, 14),
    );
    final results = findTodayTrips(
      trips: [today, empty],
      now: DateTime.utc(2027, 3, 14, 2),
      zoneForTrip: (_) => 'Asia/Taipei',
    );
    expect(results.map((value) => value.nextStop), [null, null]);
    expect(results.last.day, isNull);
  });

  test('uses daylight saving for IANA time zones', () {
    final instant = DateTime.utc(2027, 7, 2, 4, 15);
    final york = TripLocalTime.at(instant, 'America/New_York');
    expect(york.day, 2);
    expect(york.hour, 0);
    expect(york.timeZoneOffset, const Duration(hours: -4));
  });

  test('map link must be an explicit web URL', () {
    Uri? parse(String? url) =>
        nextStopMapUri(StopItem(title: 'A', mapUrl: url));
    expect(parse(null), isNull);
    expect(parse('not a link'), isNull);
    expect(parse('javascript:alert(1)'), isNull);
    expect(parse('https:///path'), isNull);
    expect(parse('https://x@y.example'), isNull);
    expect(
      parse(' https://maps.app.goo.gl/sample '),
      Uri.parse('https://maps.app.goo.gl/sample'),
    );
  });
}
