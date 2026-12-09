import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:trip_planner_app/core/supabase/supabase_error_formatter.dart';
import 'package:trip_planner_app/features/trips/data/models/itinerary_import.dart';
import 'package:trip_planner_app/features/trips/data/trip_store.dart';

Future<void> showItineraryImport(
  BuildContext context, {
  required String tripId,
  required TripStore store,
}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ImportDialog(tripId: tripId, store: store),
    );

class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.tripId, required this.store});

  final String tripId;
  final TripStore store;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  bool _busy = false;
  String? _message;
  Map<String, dynamic>? _document;
  List<ItineraryImportChange>? _changes;

  Future<void> _selectFile() async {
    setState(() {
      _busy = true;
      _message = null;
      _document = null;
      _changes = null;
    });
    try {
      final selected = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: false,
        withReadStream: true,
      );
      if (selected == null || !mounted) return;
      final file = selected.files.single;
      if (!file.name.toLowerCase().endsWith('.json')) {
        throw const FormatException('只接受 .json 檔。');
      }
      final stream = file.readStream;
      if (file.size > itineraryImportMaxBytes || stream == null) {
        throw const FormatException('請選擇 1 MB 以內的 JSON 檔。');
      }
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        if (chunk.length + buffer.length > itineraryImportMaxBytes) {
          throw const FormatException('JSON 檔不能超過 1 MB。');
        }
        buffer.add(chunk);
      }
      if (!mounted) return;
      final doc = decodeItineraryImport(buffer.takeBytes(), widget.tripId);
      final result =
          await widget.store.importItinerary(widget.tripId, doc, apply: false);
      if (!mounted) return;
      setState(() {
        _document = doc;
        _changes = result.changes;
      });
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final document = _document;
    if (_busy || document == null || _changes?.isEmpty != false) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await widget.store
          .importItinerary(widget.tripId, document, apply: true);
      if (!mounted) return;
      setState(() {
        _message = result.refreshed
            ? '已更新行程（${result.changes.length} 筆差異）。'
            : '已更新行程，請重新整理查看最新資料。';
        _document = null;
        _changes = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _message = _errorText(error);
        _document = null;
        _changes = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _errorText(Object error) {
    if (error is FormatException) return error.message;
    if (error is PostgrestException &&
        const ['22023', 'PT409', '42501'].contains(error.code)) {
      return error.message;
    }
    return SupabaseErrorFormatter.userMessage(error);
  }

  Future<void> _downloadSample() async {
    try {
      await FilePicker.platform.saveFile(
        dialogTitle: '下載行程 JSON 範例',
        fileName: 'trip-itinerary-example.json',
        bytes: Uint8List.fromList(utf8.encode(itinerarySample)),
      );
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
    }
  }

  Future<void> _copyPrompt() async {
    try {
      await Clipboard.setData(const ClipboardData(text: itineraryAiPrompt));
      if (mounted) setState(() => _message = '已複製 AI 提示詞。');
    } catch (error) {
      if (mounted) setState(() => _message = _errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final changes = _changes;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('匯入行程 JSON'),
        content: SizedBox(
          width: 560,
          height: MediaQuery.sizeOf(context).height * 0.47,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: ListView(
                  children: [
                    if (_message != null) Text(_message!),
                    if (changes == null) ...[
                      const Text('先從目前旅程匯出 JSON，再請你選用的 AI 調整。'
                          '保留旅程 ID、日期 ID、既有景點 ID 和修訂版本。'
                          '新增景點省略 stop_id；時間使用旅程當地 HH:mm 或 null。'
                          '只收 UTF-8 JSON，不會自動傳到 AI。'),
                      const SizedBox(height: 8),
                      const Text('範例是虛構資料，不能直接覆寫你的旅程。'),
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: _busy ? null : _downloadSample,
                            child: const Text('下載範例 JSON'),
                          ),
                          TextButton(
                            onPressed: _busy ? null : _copyPrompt,
                            child: const Text('複製 AI 提示詞'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Text(changes.isEmpty
                          ? '沒有可套用的差異。'
                          : '預覽：${changes.length} 筆差異'),
                      const Text('省略的景點不會刪除，會保留在原日期，排在 JSON 列出的景點後方。'),
                      for (final entry in changes) _ChangeCard(change: entry),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('關閉'),
          ),
          if (changes == null || changes.isEmpty)
            FilledButton(
              onPressed: _busy ? null : _selectFile,
              child: const Text('選擇 JSON'),
            )
          else ...[
            TextButton(
              onPressed: _busy ? null : _selectFile,
              child: const Text('換一個檔案'),
            ),
            FilledButton(
              onPressed: _busy ? null : _apply,
              child: const Text('確認更新'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChangeCard extends StatelessWidget {
  const _ChangeCard({required this.change});

  final ItineraryImportChange change;
  static const _labels = {
    'title': '名稱',
    'time': '抵達時間',
    'note': '備註',
    'badge': '標籤',
    'map_url': '地圖連結',
  };

  String _show(Object? value) => value == null || value == '' ? '未填' : '$value';

  @override
  Widget build(BuildContext context) {
    final before = change.before;
    final after = change.after;
    final labels = [
      if (change.isNew) '新增',
      if (change.moved) '跨日',
      if (!change.moved && change.reordered) '排序',
      if (before != null &&
          _labels.keys.any((key) => before[key] != after[key]))
        '修改',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${labels.join('、')}：${after['title']}',
                style: Theme.of(context).textTheme.titleSmall),
            Text(before == null
                ? '${after['date']}・第 ${after['position']} 站'
                : '${before['date']}・第 ${before['position']} 站 → '
                    '${after['date']}・第 ${after['position']} 站'),
            for (final entry in _labels.entries)
              if (before != null
                  ? before[entry.key] != after[entry.key]
                  : entry.key != 'title' && after[entry.key] != null)
                Text(before == null
                    ? '${entry.value}：${_show(after[entry.key])}'
                    : '${entry.value}：${_show(before[entry.key])} → ${_show(after[entry.key])}'),
          ],
        ),
      ),
    );
  }
}
