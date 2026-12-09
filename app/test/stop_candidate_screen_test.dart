import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_candidate_service.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/stop_candidate_screen.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

class _Repository implements StopCandidateRepository {
  bool failSchedule = false;
  List<String>? saved;
  int scheduleAttempts = 0;

  @override
  Future<List<StopCandidate>> load(String tripId) async => const [
    StopCandidate(id: 'c1', title: '候選餐廳'),
  ];

  @override
  Future<StopCandidate> add(String tripId, String title, String? mapUrl) async {
    saved = [tripId, title, mapUrl ?? ''];
    return StopCandidate(id: 'new', title: title, mapUrl: mapUrl);
  }

  @override
  Future<void> schedule(String tripId, String candidateId, String dayId) async {
    scheduleAttempts++;
    if (failSchedule) throw StateError('Test failure');
  }
}

TripSummary _trip({bool viewer = false}) => TripSummary(
  id: 'trip',
  title: '旅程',
  dateRange: '',
  role: viewer ? TripRole.guest : TripRole.owner,
  days: const [
    TripDay(
      id: 'day',
      label: '第一天',
      dateLabel: '3/14',
      subtitle: '',
      stops: [],
    ),
  ],
);

Future<void> _show(
  WidgetTester tester,
  _Repository repository, {
  bool viewer = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: StopCandidateScreen(
        trip: _trip(viewer: viewer),
        repository: repository,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('viewer can see candidates without add or conversion actions', (
    tester,
  ) async {
    await _show(tester, _Repository(), viewer: true);
    expect(find.text('候選餐廳'), findsOneWidget);
    expect(find.text('新增候選地點'), findsNothing);
    expect(find.text('排入日期'), findsNothing);
  });

  testWidgets('add validates, trims and displays candidate without a date', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo);
    await tester.tap(find.text('新增候選地點'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存候選地點'));
    await tester.pumpAndSettle();
    expect(find.text('請輸入候選名稱'), findsOneWidget);
    expect(repo.saved, isNull);
    await tester.enterText(find.byType(TextFormField).first, '  美術館  ');
    await tester.enterText(find.byType(TextFormField).last, 'javascript:no');
    await tester.tap(find.text('儲存候選地點'));
    await tester.pumpAndSettle();
    expect(find.text('請輸入有效的 http 或 https 網址'), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField).last,
      'https://maps.example.test',
    );
    await tester.tap(find.text('儲存候選地點'));
    await tester.pumpAndSettle();
    expect(repo.saved, ['trip', '美術館', 'https://maps.example.test']);
    expect(find.text('美術館'), findsOneWidget);
  });

  testWidgets('failed scheduling keeps candidate and provides retry feedback', (
    tester,
  ) async {
    final repo = _Repository()..failSchedule = true;
    await _show(tester, repo);
    await tester.tap(find.text('排入日期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一天 · 3/14'));
    await tester.pumpAndSettle();
    expect(repo.scheduleAttempts, 1);
    expect(find.text('候選餐廳'), findsOneWidget);
    expect(find.textContaining('未能排入行程'), findsOneWidget);
  });
}
