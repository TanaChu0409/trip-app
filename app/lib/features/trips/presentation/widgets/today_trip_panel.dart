import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/presentation/today_trip.dart';
import 'package:url_launcher/url_launcher.dart';

class TodayTripPanel extends StatefulWidget {
  const TodayTripPanel({
    super.key,
    required this.trips,
    required this.onOpenDay,
    this.now = DateTime.now,
    this.openMap = launchUrl,
  });

  final List<TripSummary> trips;
  final void Function(String tripId, String dayId) onOpenDay;
  final DateTime Function() now;
  final Future<bool> Function(Uri, {LaunchMode mode}) openMap;

  @override
  State<TodayTripPanel> createState() => _TodayTripPanelState();
}

class _TodayTripPanelState extends State<TodayTripPanel>
    with WidgetsBindingObserver {
  String? _selectedTripId;
  SharedPreferences? _preferences;
  Timer? _timer;

  static String _zoneKey(String tripId) => 'today_trip_time_zone.v1.$tripId';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleRefresh();
    unawaited(_loadPreferences());
  }

  Future<void> _loadPreferences() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (mounted) setState(() => _preferences = preferences);
    } catch (_) {
      // Device time still works if local preference storage is unavailable.
    }
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    final now = widget.now();
    final elapsed = now.second * 1000 + now.millisecond;
    _timer = Timer(Duration(milliseconds: 60000 - elapsed), () {
      if (!mounted) return;
      setState(() {});
      _scheduleRefresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {});
      _scheduleRefresh();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String? _zoneForTrip(TripSummary trip) {
    final value = _preferences?.get(_zoneKey(trip.id));
    return value is String && TripLocalTime.isKnownZone(value) ? value : null;
  }

  Future<void> _setZone(BuildContext context, String? currentTripId) async {
    final preferences = _preferences;
    if (preferences == null) return;
    final chosen = await showDialog<({String tripId, String? zone})>(
      context: context,
      builder: (context) => _TimeZoneDialog(
        trips: widget.trips,
        currentTripId: currentTripId,
        zoneForTrip: _zoneForTrip,
      ),
    );
    if (!mounted || !context.mounted || chosen == null) return;

    try {
      final zone = chosen.zone;
      final key = _zoneKey(chosen.tripId);
      final saved = zone == null
          ? await preferences.remove(key)
          : await preferences.setString(key, zone);
      if (!saved) throw StateError('Could not save the trip time zone.');
      if (mounted) setState(() => _selectedTripId = chosen.tripId);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('無法儲存時區，請稍後再試')));
    }
  }

  Future<void> _openMap(BuildContext context, Uri uri) async {
    try {
      if (await widget.openMap(uri, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {
      // Preserve the itinerary action even if the platform cannot open a link.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('無法開啟地圖連結')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final upcoming = findTodayTrips(
      trips: widget.trips,
      now: widget.now(),
      zoneForTrip: _zoneForTrip,
    );
    final selected = upcoming.isEmpty
        ? null
        : upcoming.firstWhere(
            (entry) => entry.trip.id == _selectedTripId,
            orElse: () => upcoming.first,
          );
    final day = selected?.day;
    final next = selected?.nextStop;
    final reservations = (day?.stops ?? const <StopItem>[])
        .where((stop) => stop.reservation != null)
        .toList()
      ..sort((a, b) =>
          a.reservation!.localTime.compareTo(b.reservation!.localTime));
    final map = nextStopMapUri(next);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('今天的旅程', style: theme.textTheme.titleLarge),
                ),
                if (widget.trips.isNotEmpty && _preferences != null)
                  IconButton(
                    tooltip: '設定旅程時區',
                    onPressed: () => _setZone(context, selected?.trip.id),
                    icon: const Icon(Icons.public),
                  ),
              ],
            ),
            if (selected == null)
              const Text('今天沒有進行中的旅程。')
            else ...[
              if (upcoming.length > 1)
                DropdownButton<String>(
                  isExpanded: true,
                  value: selected.trip.id,
                  hint: const Text('切換今日旅程'),
                  items: [
                    for (final entry in upcoming)
                      DropdownMenuItem(
                        value: entry.trip.id,
                        child: Text(
                          entry.trip.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() => _selectedTripId = value),
                )
              else
                Text(selected.trip.title, style: theme.textTheme.titleMedium),
              Text(
                '${_formatDate(selected.localNow)} · '
                '${_zoneForTrip(selected.trip) ?? '裝置時區'}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (next != null) ...[
                Text('下一站', style: theme.textTheme.labelLarge),
                Text(
                  '${next.timeLabel} · ${next.title}',
                  style: theme.textTheme.titleMedium,
                ),
                if (map == null) const Text('這一站沒有可開啟的地圖連結。'),
              ] else if (day == null || day.stops.isEmpty)
                const Text('今天還沒有安排景點。')
              else ...[
                const Text('今天沒有可判斷的下一站，請查看今日行程。'),
                const SizedBox(height: 4),
                for (final stop in sortStopsChronologically(day.stops).take(3))
                  Text(
                    '${scheduledStopMinute(stop) == null ? '未排時間' : stop.timeLabel} · '
                    '${stop.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
              if (reservations.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('今日需準時', style: theme.textTheme.labelLarge),
                for (final stop in reservations.take(3))
                  Text(
                    '${stop.reservation!.localTime} · ${stop.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (reservations.length > 3)
                  Text('另有 ${reservations.length - 3} 筆，請查看今日行程。'),
              ],
              if (map != null || day != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (map != null)
                      FilledButton.icon(
                        onPressed: () => _openMap(context, map),
                        icon: const Icon(Icons.map_outlined),
                        label: const Text('開啟下一站地圖'),
                      ),
                    if (day != null)
                      TextButton(
                        onPressed: () =>
                            widget.onOpenDay(selected.trip.id, day.id),
                        child: const Text('查看今日行程'),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimeZoneDialog extends StatefulWidget {
  const _TimeZoneDialog({
    required this.trips,
    required this.currentTripId,
    required this.zoneForTrip,
  });

  final List<TripSummary> trips;
  final String? currentTripId;
  final String? Function(TripSummary) zoneForTrip;

  @override
  State<_TimeZoneDialog> createState() => _TimeZoneDialogState();
}

class _TimeZoneDialogState extends State<_TimeZoneDialog> {
  late TripSummary _trip;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _trip = widget.trips.firstWhere(
      (trip) => trip.id == widget.currentTripId,
      orElse: () => widget.trips.first,
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase().replaceAll(' ', '_');
    final zones = query.isEmpty
        ? [
            if (widget.zoneForTrip(_trip) case final String current) current,
            ...[
              'Asia/Taipei',
              'Asia/Tokyo',
              'Asia/Seoul',
              'Asia/Hong_Kong',
              'Asia/Bangkok',
              'Europe/London',
              'America/Los_Angeles',
              'America/New_York',
            ].where((zone) => zone != widget.zoneForTrip(_trip)),
          ]
        : TripLocalTime.zoneNames
            .where((zone) => zone.toLowerCase().contains(query))
            .toList(growable: false);
    return AlertDialog(
      title: const Text('設定旅程時區'),
      content: SizedBox(
        width: 360,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('設定只套用到這台裝置。未設定時使用裝置時區。'),
            if (widget.trips.length > 1)
              DropdownButton<String>(
                isExpanded: true,
                value: _trip.id,
                items: [
                  for (final trip in widget.trips)
                    DropdownMenuItem(
                      value: trip.id,
                      child: Text(trip.title, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (id) {
                  if (id == null) return;
                  setState(
                    () => _trip = widget.trips.firstWhere((t) => t.id == id),
                  );
                },
              ),
            TextField(
              decoration: const InputDecoration(labelText: '搜尋時區，例如 Seoul'),
              onChanged: (value) => setState(() => _query = value),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: zones.length + 1,
                itemBuilder: (context, index) {
                  final zone = index == 0 ? null : zones[index - 1];
                  return ListTile(
                    dense: true,
                    title: Text(zone ?? '裝置時區'),
                    selected: zone == widget.zoneForTrip(_trip),
                    onTap: () => Navigator.of(
                      context,
                    ).pop((tripId: _trip.id, zone: zone)),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

String _formatDate(DateTime date) =>
    '${date.year}/${date.month.toString().padLeft(2, '0')}/'
    '${date.day.toString().padLeft(2, '0')}';
