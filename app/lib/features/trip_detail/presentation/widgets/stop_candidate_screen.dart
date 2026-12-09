import 'package:flutter/material.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_candidate_service.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

class StopCandidateScreen extends StatefulWidget {
  const StopCandidateScreen({
    super.key,
    required this.trip,
    this.repository = const StopCandidateService(),
  });

  final TripSummary trip;
  final StopCandidateRepository repository;

  @override
  State<StopCandidateScreen> createState() => _StopCandidateScreenState();
}

class _StopCandidateScreenState extends State<StopCandidateScreen> {
  List<StopCandidate>? _candidates;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
      _saveError = null;
    });
    try {
      final items = await widget.repository.load(widget.trip.id);
      if (mounted) setState(() => _candidates = items);
    } catch (_) {
      if (mounted) setState(() => _loadError = '無法讀取候選地點，請重新整理。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final draft = await showDialog<({String title, String? mapUrl})>(
      context: context,
      builder: (_) => const _CandidateForm(),
    );
    if (!mounted || draft == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final candidate = await widget.repository.add(
        widget.trip.id,
        draft.title,
        draft.mapUrl,
      );
      if (mounted) {
        setState(() => _candidates = [...?_candidates, candidate]);
      }
    } catch (_) {
      if (mounted) setState(() => _saveError = '未能新增候選地點，請重試。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _schedule(StopCandidate candidate) async {
    final dayId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('排入哪一天？'),
        children: [
          for (final day in widget.trip.days)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(day.id),
              child: Text('${day.label} · ${day.dateLabel}'),
            ),
        ],
      ),
    );
    if (!mounted || dayId == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.repository.schedule(widget.trip.id, candidate.id, dayId);
      if (!mounted) return;
      Navigator.of(context).pop(dayId);
    } catch (_) {
      if (mounted) {
        setState(() => _saveError = '未能排入行程。若旅伴剛調整清單，請重新整理。');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.trip;
    final ready = !_loading && !_saving && _loadError == null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('候選地點'),
          actions: [
            IconButton(
              tooltip: '重新整理候選地點',
              onPressed: _loading || _saving ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(trip.canEdit ? '先收集想去的地方，確定日期後再排入行程。' : '你可以查看候選地點。'),
                  if (_loadError case final String error) Text(error),
                  if (_saveError case final String error)
                    Semantics(liveRegion: true, child: Text(error)),
                  if (_loadError == null && (_candidates?.isEmpty ?? true))
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('還沒有候選地點。'),
                    ),
                  if (trip.canEdit)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: ready ? _add : null,
                        icon: const Icon(Icons.add),
                        label: const Text('新增候選地點'),
                      ),
                    ),
                  for (final candidate
                      in _candidates ?? const <StopCandidate>[])
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              candidate.title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (candidate.mapUrl case final String link)
                              SelectableText(link),
                            if (trip.canEdit)
                              TextButton(
                                onPressed: ready && trip.days.isNotEmpty
                                    ? () => _schedule(candidate)
                                    : null,
                                child: const Text('排入日期'),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _CandidateForm extends StatefulWidget {
  const _CandidateForm();

  @override
  State<_CandidateForm> createState() => _CandidateFormState();
}

class _CandidateFormState extends State<_CandidateForm> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _map = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('新增候選地點'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _title,
            decoration: const InputDecoration(labelText: '候選名稱'),
            maxLength: 160,
            validator: (value) =>
                (value ?? '').trim().isEmpty ? '請輸入候選名稱' : null,
          ),
          TextFormField(
            controller: _map,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '地圖連結（選填）'),
            validator: (value) => StopCandidate.validateMapUrl(value ?? ''),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final map = _map.text.trim();
          Navigator.of(
            context,
          ).pop((title: _title.text.trim(), mapUrl: map.isEmpty ? null : map));
        },
        child: const Text('儲存候選地點'),
      ),
    ],
  );
}
