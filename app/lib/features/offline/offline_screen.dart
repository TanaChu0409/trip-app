import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner_app/features/auth/data/auth_service.dart';
import 'package:trip_planner_app/features/offline/offline_copy.dart';
import 'package:trip_planner_app/features/offline/offline_network.dart';
import 'package:trip_planner_app/features/offline/offline_shell.dart';

String offlineSyncLabel(DateTime syncedAt) =>
    '最後同步：${DateFormat('yyyy-MM-dd HH:mm').format(syncedAt.toLocal())}（此裝置時間）';

class OfflineScreen extends ConsumerStatefulWidget {
  const OfflineScreen({super.key, this.tripId});
  final String? tripId;

  @override
  ConsumerState<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends ConsumerState<OfflineScreen> {
  final _preferences = SharedPreferences.getInstance();
  final _font = loadOfflineFont();
  StreamSubscription<dynamic>? _subscription;

  @override
  void initState() {
    super.initState();
    // Account changes invalidate the displayed snapshot immediately. The
    // repository is always opened with the current, not the previous, user ID.
    _subscription = ref.read(authServiceProvider).authStateChanges.listen(
      (_) {
        if (mounted) setState(() {});
      },
      onError: (Object _) {},
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _font,
        builder: (context, font) {
          final theme = Theme.of(context);
          return Theme(
            data: font.data == null
                ? theme
                : theme.copyWith(
                    textTheme: theme.textTheme.apply(fontFamily: font.data),
                    primaryTextTheme:
                        theme.primaryTextTheme.apply(fontFamily: font.data),
                  ),
            child: Builder(builder: _buildPage),
          );
        },
      );

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('離線行程'),
        leading: widget.tripId == null
            ? null
            : BackButton(onPressed: () => context.go('/offline')),
        actions: [
          ListenableBuilder(
            listenable: ref.watch(offlineNetworkProvider),
            builder: (context, _) => TextButton(
              onPressed: ref.read(offlineNetworkProvider).isOffline
                  ? null
                  : () => context.go('/trips'),
              child: const Text('回線上旅程'),
            ),
          ),
        ],
      ),
      body: FutureBuilder<SharedPreferences>(
        future: _preferences,
        builder: (context, snap) {
          if (snap.hasError) {
            return const Center(child: Text('無法讀取此裝置的離線行程。'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final userId = ref.read(authServiceProvider).currentUser?.id;
          if (userId == null) {
            return const Center(child: Text('請連線並登入原帳號後再查看。'));
          }
          final saved = OfflineCopies(snap.data!);
          final id = widget.tripId;
          final copy = id == null ? null : saved.get(userId, id);
          final copies =
              id == null ? saved.list(userId) : const <OfflineCopy>[];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const ListTile(
                leading: Icon(Icons.cloud_off_outlined),
                title: Text('離線副本（唯讀）'),
                subtitle: Text('以下是最後下載的資料，可能不是最新版本。照片和外部地圖不提供離線使用。'),
              ),
              if (id == null) ...[
                for (final entry in copies)
                  ListTile(
                    title: Text(entry.title),
                    subtitle: Text(offlineSyncLabel(entry.syncedAt)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        context.go('/offline/${Uri.encodeComponent(entry.id)}'),
                  ),
                if (copies.isEmpty) const _NoCopy(),
              ] else if (copy == null)
                const _NoCopy()
              else ...[
                OfflineCopyDetails(copy: copy),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () async {
                    try {
                      await saved.remove(userId, copy.id);
                      if (context.mounted) context.go('/offline');
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('移除失敗，請重試。')),
                        );
                      }
                    }
                  },
                  child: const Text('移除此裝置的副本'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _NoCopy extends StatelessWidget {
  const _NoCopy();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(16),
        child: Text('尚未下載離線副本。連線時進入旅程，從「旅程操作」選擇「下載供離線查看」。'),
      );
}

class OfflineCopyDetails extends StatelessWidget {
  const OfflineCopyDetails({super.key, required this.copy});

  final OfflineCopy copy;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(copy.title, style: Theme.of(context).textTheme.headlineSmall),
          Text(offlineSyncLabel(copy.syncedAt)),
          for (final day in copy.days) ...[
            const SizedBox(height: 20),
            Text('${day.label} · ${day.date}',
                style: Theme.of(context).textTheme.titleMedium),
            if (day.stops.isEmpty) const Text('沒有安排景點。'),
            for (final stop in day.stops)
              Card(
                child: ListTile(
                  title: Text(stop.title),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(stop.time?.isNotEmpty == true ? stop.time! : '未排時間'),
                      if (stop.reservationTime case final String time)
                        Text('需準時 · $time（旅程當地時間）'),
                      if (stop.meeting case final String meeting)
                        Text('集合：$meeting'),
                      if (stop.address case final String address) ...[
                        Text('集合地址：$address'),
                        TextButton.icon(
                          icon: const Icon(Icons.copy_outlined),
                          label: const Text('複製集合地址'),
                          onPressed: () => _copyAddress(context, address),
                        ),
                      ],
                      if (stop.note?.trim().isNotEmpty == true)
                        Text(stop.note!),
                      if (stop.map?.trim().isNotEmpty == true)
                        SelectableText('地圖／地址：${stop.map!}'),
                    ],
                  ),
                ),
              ),
          ],
        ],
      );

  Future<void> _copyAddress(BuildContext context, String address) async {
    var message = '已複製集合地址';
    try {
      await Clipboard.setData(ClipboardData(text: address));
    } catch (_) {
      message = '無法複製集合地址';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }
}
