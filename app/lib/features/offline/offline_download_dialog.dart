import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/features/offline/offline_copy.dart';
import 'package:trip_planner_app/features/offline/offline_screen.dart';
import 'package:trip_planner_app/features/offline/offline_shell.dart';
import 'package:trip_planner_app/features/trips/data/trip_service.dart';

Future<void> showOfflineDownload(BuildContext context, String tripId) async {
  final userId = Supabase.instance.client.auth.currentUser?.id;
  if (userId == null) return;
  final saved = OfflineCopies(await SharedPreferences.getInstance());
  if (!context.mounted ||
      Supabase.instance.client.auth.currentUser?.id != userId) {
    return;
  }
  final open = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _DownloadDialog(saved: saved, tripId: tripId, userId: userId),
  );
  if (open == true &&
      context.mounted &&
      Supabase.instance.client.auth.currentUser?.id == userId) {
    context.go('/offline/${Uri.encodeComponent(tripId)}');
  }
}

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({
    required this.saved,
    required this.tripId,
    required this.userId,
  });
  final OfflineCopies saved;
  final String tripId;
  final String userId;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  bool _busy = false;
  bool _failed = false;

  bool get _sameAccount =>
      Supabase.instance.client.auth.currentUser?.id == widget.userId;

  Future<void> _download() async {
    setState(() {
      _failed = false;
      _busy = true;
    });
    try {
      // Cache the app shell first, so no successful status is shown if a
      // private-browsing / storage restriction prevents offline cold start.
      await prepareOfflineShell();
      if (!mounted || !_sameAccount) return;
      final trip = await TripService.instance
          .fetchTripById(widget.tripId)
          .timeout(const Duration(seconds: 20));
      if (!mounted || !_sameAccount) return;
      if (trip == null) throw StateError('Trip unavailable');
      final copy = OfflineCopy.fromTrip(trip, DateTime.now());
      await widget.saved.save(widget.userId, copy);
      if (!_sameAccount) await widget.saved.clear(widget.userId);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy =
        _sameAccount ? widget.saved.get(widget.userId, widget.tripId) : null;
    return AlertDialog(
      title: const Text('下載供離線查看'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('將這趟旅程的日期、時間、景點、備註和地圖連結文字儲存在此裝置。離線副本只能閱讀，不會下載照片或地圖。'),
          const SizedBox(height: 12),
          if (_busy) ...[
            const LinearProgressIndicator(),
            const Text('正在下載…'),
          ] else if (copy != null) ...[
            const Text('已下載到此裝置'),
            Text(offlineSyncLabel(copy.syncedAt)),
          ] else
            const Text('尚未下載'),
          if (_failed) const Text('無法下載，請確認連線、旅程權限與瀏覽器儲存空間後再試。'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('關閉'),
        ),
        if (copy != null && !_busy)
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('查看離線副本'),
          ),
        FilledButton(
          onPressed: _busy || !_sameAccount ? null : _download,
          child: Text(copy == null ? '下載' : '更新離線副本'),
        ),
      ],
    );
  }
}
