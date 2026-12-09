import 'package:trip_planner_app/core/diagnostics/diagnostic_log.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:trip_planner_app/core/supabase/supabase_error_formatter.dart';
import 'package:trip_planner_app/core/supabase/supabase_session_guard.dart';
import 'package:trip_planner_app/core/theme/app_theme.dart';
import 'package:trip_planner_app/core/ui/app_scaffold_messenger.dart';
import 'package:trip_planner_app/features/auth/data/session_expiry_handler.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_photo_service.dart';
import 'package:trip_planner_app/features/trip_detail/data/stop_service.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/stop_photo_image.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/data/models/stop_transition.dart';
import 'package:trip_planner_app/features/trips/data/trip_store.dart';
import 'package:trip_planner_app/features/trips/presentation/widgets/trip_color_picker.dart';

class StopFormScreen extends StatefulWidget {
  const StopFormScreen({
    super.key,
    required this.tripId,
    required this.dayId,
    this.stopId,
  });

  final String tripId;
  final String dayId;
  final String? stopId;

  @override
  State<StopFormScreen> createState() => _StopFormScreenState();
}

class _StopFormScreenState extends State<StopFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _parkingSectionKey = GlobalKey();
  final _transitionSectionKey = GlobalKey();
  final _endTimeController = TextEditingController();
  final _travelMinutesController = TextEditingController();
  final _reservationSectionKey = GlobalKey();
  final _reservationTime = TextEditingController();
  final _reservationMeeting = TextEditingController();
  final _reservationAddress = TextEditingController();
  final _reservationUrl = TextEditingController();
  bool _hasReservation = false;
  final _scrollController = ScrollController();
  bool _showMoreOptions = false;
  final _titleController = TextEditingController();
  final _timeController = TextEditingController();
  final _noteController = TextEditingController();
  final _badgeController = TextEditingController();
  final _mapUrlController = TextEditingController();
  final List<_ParkingSpotDraft> _parkingSpots = [];
  final TripStore _tripStore = TripStore.instance;
  final StopPhotoService _photoService = StopPhotoService.instance;
  final ImagePicker _imagePicker = ImagePicker();

  String? _selectedColor;
  final Map<String, String> _colorNameChanges = {};
  bool _isHighlight = false;
  bool _isSaving = false;
  bool _initialized = false;
  String? _selectedDayId;

  // Photos already stored in Supabase (from the existing stop).
  final List<StopPhoto> _existingPhotos = [];
  // Photos picked from the gallery but not yet uploaded.
  final List<_PendingPhoto> _pendingPhotos = [];
  // Existing photos queued for deletion on save.
  final List<StopPhoto> _photosToDelete = [];

  int get _totalPhotoCount => _existingPhotos.length + _pendingPhotos.length;

  bool get _isEditMode => widget.stopId != null;

  @override
  void initState() {
    super.initState();
    _tripStore.addListener(_handleTripStoreChanged);
    _tripStore.ensureLoaded();
  }

  @override
  void dispose() {
    _tripStore.removeListener(_handleTripStoreChanged);
    _scrollController.dispose();
    _titleController.dispose();
    _timeController.dispose();
    _noteController.dispose();
    _badgeController.dispose();
    _mapUrlController.dispose();
    _reservationTime.dispose();
    _reservationMeeting.dispose();
    _reservationAddress.dispose();
    _reservationUrl.dispose();
    _endTimeController.dispose();
    _travelMinutesController.dispose();
    for (final parkingSpot in _parkingSpots) {
      parkingSpot.dispose();
    }
    super.dispose();
  }

  void _handleTripStoreChanged() {
    if (mounted) setState(() {});
  }

  TripSummary? get _trip => _tripStore.findById(widget.tripId);

  TripDay? get _day => _tripStore.findDay(widget.tripId, widget.dayId);

  StopItem? get _currentStop {
    final stopId = widget.stopId;
    if (stopId == null) {
      return null;
    }

    return _tripStore.findStop(widget.tripId, widget.dayId, stopId);
  }

  @override
  Widget build(BuildContext context) {
    _initializeFormIfNeeded();
    final trip = _trip;
    final day = _day;
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    final stopMissing = _isEditMode && _currentStop == null && !_isSaving;
    if (_tripStore.isLoading && (trip == null || stopMissing)) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (trip == null || day == null || stopMissing) {
      return Scaffold(
        appBar: AppBar(title: const Text('找不到行程')),
        body: const Center(child: Text('這個行程地點不存在或已被刪除。')),
      );
    }

    final isReadOnly = trip.isReadOnly;
    if (isReadOnly) {
      return Scaffold(
        appBar: AppBar(title: const Text('旅程僅限查看')),
        body: Center(
          child: Text(trip.isArchived ? '旅程已封存，無法編輯地點。' : '你目前僅限查看此旅程，無法編輯地點。'),
        ),
      );
    }

    final selectedDayId = _resolveDayId(trip);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: Text(_isEditMode ? '編輯地點' : '新增地點')),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF5F9FE), Color(0xFFDDE8F3)],
          ),
        ),
        child: SafeArea(
          bottom: keyboardInset == 0,
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.only(bottom: keyboardInset),
            child: Column(
              children: [
                Expanded(
                  child: Form(
                    key: _formKey,
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildBasicFields(context, trip, selectedDayId),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _isSaving
                                ? null
                                : () {
                                    FocusScope.of(context).unfocus();
                                    setState(
                                      () =>
                                          _showMoreOptions = !_showMoreOptions,
                                    );
                                  },
                            icon: Icon(
                              _showMoreOptions
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                            label: Text(_showMoreOptions ? '收合更多選項' : '更多選項'),
                          ),
                          if (_showMoreOptions) ...[
                            const SizedBox(height: 8),
                            ..._buildMoreOptions(context, trip),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: FilledButton.icon(
                      onPressed: _isSaving ? null : _submit,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                              ),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(_isSaving ? '儲存中...' : '儲存地點'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBasicFields(
    BuildContext context,
    TripSummary trip,
    String selectedDayId,
  ) {
    return _buildSectionCard(
      context,
      title: '地點資訊',
      children: [
        TextFormField(
          controller: _titleController,
          enabled: !_isSaving,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: '地點名稱'),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return '請輸入地點名稱';
            }
            return null;
          },
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          key: ValueKey('stop-day-$selectedDayId'),
          initialValue: selectedDayId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '所屬日期'),
          items: [
            for (final item in trip.days)
              DropdownMenuItem(
                value: item.id,
                child: Text(
                  '${item.label} · ${item.dateLabel}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _isSaving
              ? null
              : (value) => setState(() => _selectedDayId = value),
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _mapUrlController,
          enabled: !_isSaving,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: '地圖連結（選填）'),
          validator: _validateOptionalUrl,
        ),
      ],
    );
  }

  List<Widget> _buildMoreOptions(BuildContext context, TripSummary trip) => [
        _buildSectionCard(
          context,
          title: '詳細資訊',
          children: [
            TextFormField(
              controller: _timeController,
              readOnly: true,
              decoration: InputDecoration(
                labelText: '抵達時間（選填）',
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_timeController.text.isNotEmpty)
                      IconButton(
                        tooltip: '清除時間',
                        onPressed: _isSaving
                            ? null
                            : () => setState(() => _timeController.clear()),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    IconButton(
                      tooltip: '選擇時間',
                      onPressed: _isSaving ? null : _pickTime,
                      icon: const Icon(Icons.access_time_rounded),
                    ),
                  ],
                ),
              ),
              onTap: _isSaving ? null : _pickTime,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _noteController,
              enabled: !_isSaving,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(labelText: '備註（選填）'),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _badgeController,
              enabled: !_isSaving,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: '標籤（選填）'),
            ),
            const SizedBox(height: 14),
            const SizedBox(height: 10),
            SwitchListTile.adaptive(
              value: _isHighlight,
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.accentStrong,
              activeTrackColor: AppColors.accentSoft,
              title: const Text('標記為重點地點'),
              subtitle: const Text('重點地點會使用較醒目的卡片底色。'),
              onChanged: _isSaving
                  ? null
                  : (value) => setState(() => _isHighlight = value),
            ),
            const SizedBox(height: 14),
            TripColorPicker(
              label: '地點顏色',
              description: '可為這個地點設定獨立顏色；未設定時沿用旅程顏色。',
              selectedColor: _selectedColor,
              showDefaultOption: true,
              defaultLabel: '沿用旅程顏色',
              savedCustomColors: trip.customStopColors,
              customColorNames: {
                ...trip.customColorNames,
                ..._colorNameChanges
              },
              onColorNamed: (hex, name) => setState(() {
                if (trip.customColorNames[hex] == name) {
                  _colorNameChanges.remove(hex);
                } else {
                  _colorNameChanges[hex] = name;
                }
              }),
              onRemoveSavedCustomColor: (color) async {
                try {
                  final removed = await _tripStore.removeCustomStopColor(
                    widget.tripId,
                    color,
                  );
                  if (!mounted) return;
                  if (removed) {
                    setState(() {});
                    return;
                  }
                  showAppSnackBar(const SnackBar(content: Text('移除旅程色票失敗')));
                } catch (error, stackTrace) {
                  DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
                  if (!mounted) return;
                  showAppSnackBar(
                    SnackBar(
                      content: Text(SupabaseErrorFormatter.userMessage(error)),
                    ),
                  );
                }
              },
              onColorChanged: (value) => setState(() => _selectedColor = value),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          context,
          key: _reservationSectionKey,
          title: '預約與集合',
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('有預約／需準時'),
              value: _hasReservation,
              onChanged: _isSaving
                  ? null
                  : (enabled) => setState(() {
                        _hasReservation = enabled;
                        if (enabled && _reservationTime.text.isEmpty) {
                          _reservationTime.text = _timeController.text;
                        }
                      }),
            ),
            if (_hasReservation) ...[
              TextFormField(
                controller: _reservationTime,
                enabled: !_isSaving,
                readOnly: true,
                onTap: _isSaving ? null : () => _pickTime(_reservationTime),
                decoration: const InputDecoration(
                  labelText: '預約時間（旅程當地時間）',
                  suffixIcon: Icon(Icons.access_time_rounded),
                ),
                validator: (_) => _validateReservationTime(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reservationMeeting,
                enabled: !_isSaving,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '集合資訊（選填）'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reservationAddress,
                enabled: !_isSaving,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '集合地址（選填）'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reservationUrl,
                enabled: !_isSaving,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: '訂位連結（選填）'),
                validator: (_) => _validateReservationUrl(),
              ),
              const Text('旅程成員可查看這些資訊，請勿填入含個資或可登入帳戶的連結。'),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          context,
          title: '地點照片',
          action: _totalPhotoCount < StopPhotoService.maxPhotos
              ? OutlinedButton.icon(
                  onPressed: _isSaving ? null : _pickPhoto,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('新增照片'),
                )
              : null,
          children: [
            Text(
              '最多 ${StopPhotoService.maxPhotos} 張，儲存時會先壓縮照片再上傳。',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.muted),
            ),
            if (_totalPhotoCount > 0) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 90,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final photo in _existingPhotos)
                      _PhotoThumbnail(
                        key: ValueKey('existing-${photo.id}'),
                        image: StopPhotoImage(
                          photo: photo,
                          imageBuilder: (context, imageUrl) => Image.network(
                            imageUrl,
                            width: 90,
                            height: 90,
                            fit: BoxFit.cover,
                          ),
                          errorBuilder: (context, _) => Container(
                            color: Colors.grey.shade200,
                            child: const Icon(
                              Icons.broken_image,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                        onDelete: _isSaving
                            ? null
                            : () => _removeExistingPhoto(photo),
                      ),
                    for (var i = 0; i < _pendingPhotos.length; i++)
                      _PhotoThumbnail(
                        key: ValueKey('pending-$i'),
                        image: Image(
                          image: MemoryImage(_pendingPhotos[i].bytes),
                          width: 90,
                          height: 90,
                          fit: BoxFit.cover,
                        ),
                        onDelete:
                            _isSaving ? null : () => _removePendingPhoto(i),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          context,
          key: _parkingSectionKey,
          title: '鄰近停車場',
          action: OutlinedButton.icon(
            onPressed: _isSaving ? null : _addParkingSpot,
            icon: const Icon(Icons.add_rounded),
            label: const Text('新增停車場'),
          ),
          children: [
            if (_parkingSpots.isEmpty)
              Text(
                '尚未加入停車場資訊。',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: AppColors.muted),
              ),
            for (var index = 0; index < _parkingSpots.length; index += 1) ...[
              _ParkingSpotFields(
                key: ValueKey(_parkingSpots[index].id ?? 'parking-$index'),
                draft: _parkingSpots[index],
                index: index,
                isSaving: _isSaving,
                onRemove: () => _removeParkingSpot(index),
              ),
              if (index != _parkingSpots.length - 1) const SizedBox(height: 12),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          context,
          key: _transitionSectionKey,
          title: '結束與交通時間',
          children: [
            TextFormField(
              controller: _endTimeController,
              enabled: !_isSaving,
              decoration: const InputDecoration(
                labelText: '預計結束時間（選填）',
                hintText: '24 小時制，例如 12:10',
              ),
              validator: (_) => _validateEndTime(),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _travelMinutesController,
              enabled: !_isSaving,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '到下一站分鐘數（選填）'),
              validator: (_) => _validateTravelMinutes(),
            ),
            const SizedBox(height: 8),
            const Text('只比對當天相鄰站點。下一站有預約時，以預約時間為準。'),
          ],
        ),
      ];

  void _initializeFormIfNeeded() {
    if (_initialized) {
      return;
    }

    final stop = _currentStop;
    if (_isEditMode && stop == null) return;
    if (stop != null) {
      _titleController.text = stop.title;
      _timeController.text = stop.timeLabel ?? '';
      _noteController.text = stop.note ?? '';
      _badgeController.text = stop.badge ?? '';
      _mapUrlController.text = stop.mapUrl ?? '';
      _endTimeController.text = stop.transition?.endTime ?? '';
      _travelMinutesController.text =
          stop.transition?.travelMinutes?.toString() ?? '';
      _selectedColor = stop.color;
      _isHighlight = stop.isHighlight;
      final reservation = stop.reservation;
      if (reservation != null) {
        _hasReservation = true;
        _reservationTime.text = reservation.localTime;
        _reservationMeeting.text = reservation.meeting ?? '';
        _reservationAddress.text = reservation.address ?? '';
        _reservationUrl.text = reservation.url ?? '';
      }
      for (final parkingSpot in stop.parkingSpots) {
        _parkingSpots.add(_ParkingSpotDraft.fromParkingSpot(parkingSpot));
      }
      _existingPhotos.addAll(stop.photos);
    }

    _initialized = true;
  }

  Widget _buildSectionCard(
    BuildContext context, {
    Key? key,
    required String title,
    required List<Widget> children,
    Widget? action,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (action != null) action,
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Future<void> _pickTime([TextEditingController? field]) async {
    final controller = field ?? _timeController;
    final initialTime = _parseTime(controller.text) ?? TimeOfDay.now();
    final selected = await showTimePicker(
      context: context,
      initialTime: initialTime,
    );

    if (!mounted || selected == null) {
      return;
    }

    setState(() {
      controller.text = _formatTime(selected);
    });
  }

  void _addParkingSpot() {
    setState(() {
      _parkingSpots.add(_ParkingSpotDraft.empty());
    });
  }

  void _removeParkingSpot(int index) {
    setState(() {
      final removed = _parkingSpots.removeAt(index);
      removed.dispose();
    });
  }

  Future<void> _pickPhoto() async {
    if (_totalPhotoCount >= StopPhotoService.maxPhotos) return;

    final picked = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      // Do not apply additional lossy pre-compression via picker —
      // our StopPhotoService handles compression.
      imageQuality: 100,
    );
    if (picked == null || !mounted || _isSaving) return;

    final bytes = await picked.readAsBytes();
    if (!mounted || _isSaving) return;
    setState(() {
      _pendingPhotos.add(_PendingPhoto(bytes: bytes));
    });
  }

  void _removeExistingPhoto(StopPhoto photo) {
    setState(() {
      _existingPhotos.remove(photo);
      _photosToDelete.add(photo);
    });
  }

  void _removePendingPhoto(int index) {
    setState(() {
      _pendingPhotos.removeAt(index);
    });
  }

  String _resolveDayId(TripSummary trip) {
    final selected = _selectedDayId;
    if (selected != null && trip.days.any((day) => day.id == selected)) {
      return selected;
    }
    return widget.dayId;
  }

  String? _validateReservationTime() =>
      StopReservation.isLocalTime(_reservationTime.text) ? null : '請選擇預約時間';

  String? _validateReservationUrl() {
    final url = _cleanOptional(_reservationUrl.text);
    return url == null || StopReservation.webUri(url) != null
        ? null
        : '請輸入 http 或 https 網址';
  }

  String? _validateEndTime() {
    final value = _endTimeController.text.trim();
    if (value.isEmpty) return null;
    final minute = StopTransition.dayMinute(value);
    if (minute == null) return '請輸入 24 小時制時間，例如 12:10';
    final start = StopTransition.dayMinute(_timeController.text.trim());
    if (start != null && minute < start) return '結束時間不能早於同日的抵達時間';
    return null;
  }

  String? _validateTravelMinutes() {
    final value = _travelMinutesController.text.trim();
    if (value.isEmpty) return null;
    final minutes = int.tryParse(value);
    if (!RegExp(r'^[0-9]+$').hasMatch(value) ||
        minutes == null ||
        minutes > StopTransition.maxTravelMinutes) {
      return '請輸入 0 至 1439 的整數分鐘數';
    }
    return null;
  }

  StopTransition? _transitionDraft() {
    final endTime = _cleanOptional(_endTimeController.text);
    final travel = int.tryParse(_travelMinutesController.text.trim());
    return endTime == null && travel == null
        ? null
        : StopTransition(endTime: endTime, travelMinutes: travel);
  }

  Future<void> _submit() async {
    final trip = _trip;
    if (trip == null || trip.isReadOnly || _isSaving) return;
    FocusScope.of(context).unfocus();
    final basicFieldsValid = _titleController.text.trim().isNotEmpty &&
        _validateOptionalUrl(_mapUrlController.text) == null;
    if (!basicFieldsValid) {
      _formKey.currentState?.validate();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      return;
    }
    // Drafts live outside the collapsed widgets. Validate them even if
    // their fields are not mounted, then reveal errors in the form.
    final reservationInvalid = _hasReservation &&
        (_validateReservationTime() != null ||
            _validateReservationUrl() != null);
    final transitionInvalid =
        _validateEndTime() != null || _validateTravelMinutes() != null;
    if (reservationInvalid ||
        transitionInvalid ||
        _parkingSpots.any((draft) => !draft.isValid)) {
      setState(() => _showMoreOptions = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _formKey.currentState?.validate();
        final section = reservationInvalid
            ? _reservationSectionKey
            : transitionInvalid
                ? _transitionSectionKey
                : _parkingSectionKey;
        final sectionContext = section.currentContext;
        if (sectionContext != null) {
          Scrollable.ensureVisible(sectionContext, alignment: 0.1);
        }
      });
      return;
    }

    final destinationDayId = _resolveDayId(trip);
    return DiagnosticLog.instance.trace('儲存地點與照片', () async {
      final originalStop = _currentStop;

      setState(() {
        _isSaving = true;
      });

      try {
        final stop = StopItem(
          id: originalStop?.id,
          title: _titleController.text.trim(),
          timeLabel: _cleanOptional(_timeController.text),
          note: _cleanOptional(_noteController.text),
          badge: _cleanOptional(_badgeController.text),
          mapUrl: _cleanOptional(_mapUrlController.text),
          color: _selectedColor,
          isHighlight: _isHighlight,
          reservation: _hasReservation
              ? StopReservation(
                  localTime: _reservationTime.text,
                  meeting: _cleanOptional(_reservationMeeting.text),
                  address: _cleanOptional(_reservationAddress.text),
                  url: _cleanOptional(_reservationUrl.text),
                )
              : null,
          parkingSpots: [
            for (var index = 0; index < _parkingSpots.length; index += 1)
              _parkingSpots[index].toParkingSpot(index),
          ],
          photos: List<StopPhoto>.from(_existingPhotos),
          sortOrder: originalStop?.sortOrder ?? 0,
          transition: _transitionDraft(),
        );

        var successMessage = _isEditMode ? '已更新地點' : '已新增地點';
        final destinationDay = trip.days.firstWhere(
          (item) => item.id == destinationDayId,
        );
        if (_isEditMode && destinationDay.id != widget.dayId) {
          successMessage = '已移動至${destinationDay.label}';
        }
        StopItem savedStop;
        if (_isEditMode) {
          savedStop = await _tripStore.updateStop(
            tripId: widget.tripId,
            dayId: widget.dayId,
            stop: stop,
            colorNames: _colorNameChanges,
            targetDayId: destinationDay.id,
          );
        } else {
          savedStop = await _tripStore.addStop(
            tripId: widget.tripId,
            dayId: destinationDay.id,
            stop: stop,
            colorNames: _colorNameChanges,
          );
        }

        final savedStopId = savedStop.id;
        if (savedStopId != null) {
          final photoResult = await _syncStopPhotos(
            originalStop: originalStop,
            savedStop: savedStop,
            dayId: destinationDay.id,
          );
          if (photoResult != '已更新地點' && photoResult != '已新增地點') {
            successMessage = photoResult;
          }
        }

        if (!mounted) {
          return;
        }

        showAppSnackBar(SnackBar(content: Text(successMessage)));
        context.go(
          Uri(
            path: '/trips/${widget.tripId}',
            queryParameters: {'dayId': destinationDay.id},
          ).toString(),
        );
      } catch (error, stackTrace) {
        DiagnosticLog.instance.markFailed();
        DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
        if (await SessionExpiryHandler.signOutIfSessionExpired(error)) {
          return;
        }
        if (!mounted) {
          return;
        }

        showAppSnackBar(
          SnackBar(
            content: Text(
              error is StopReservationUnavailable
                  ? '預約功能尚未可用，請稍後再試。'
                  : error is StopTransitionUnavailable
                      ? '交通時間功能尚未可用，請稍後再試。'
                      : SupabaseErrorFormatter.userMessage(error),
            ),
          ),
        );
      } finally {
        if (mounted) {
          setState(() {
            _isSaving = false;
          });
        }
      }
    });
  }

  Future<String> _syncStopPhotos({
    required StopItem? originalStop,
    required StopItem savedStop,
    String? dayId,
  }) async {
    final savedDayId = dayId ?? widget.dayId;
    final savedStopId = savedStop.id;
    if (savedStopId == null) {
      return _isEditMode ? '已更新地點' : '已新增地點';
    }

    final uploadedPhotos = <StopPhoto>[];

    try {
      final nextSortOrderBase = _existingPhotos.isEmpty
          ? 0
          : _existingPhotos
                  .map((photo) => photo.sortOrder)
                  .reduce((left, right) => left > right ? left : right) +
              1;

      for (var index = 0; index < _pendingPhotos.length; index += 1) {
        final pending = _pendingPhotos[index];
        final uploadedPhoto = await _photoService.compressAndUpload(
          stopId: savedStopId,
          tripId: widget.tripId,
          sortOrder: nextSortOrderBase + index,
          bytes: pending.bytes,
        );
        uploadedPhotos.add(uploadedPhoto);
      }
    } catch (error, stackTrace) {
      DiagnosticLog.instance.markFailed();
      DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
      debugPrint(
        'Stop photo sync failed | type=${error.runtimeType} | details=${SupabaseErrorFormatter.diagnosticDetails(error)}',
      );
      final isSessionExpired = SupabaseSessionGuard.isSessionExpiredError(
        error,
      );
      await _cleanupUploadedPhotos(
        uploadedPhotos,
        handleSessionExpiry: !isSessionExpired,
      );

      final rolledBack = await _rollbackStopAfterPhotoFailure(
        originalStop: originalStop,
        savedStop: savedStop,
        dayId: savedDayId,
      );
      if (isSessionExpired) {
        await SessionExpiryHandler.signOutIfSessionExpired(error);
        rethrow;
      }

      final photoFailureMessage = SupabaseErrorFormatter.userMessage(error);
      throw StateError(
        rolledBack
            ? '地點照片上傳失敗：${_trimTrailingPeriod(photoFailureMessage)}。已還原這次變更。'
            : '地點照片上傳失敗：${_trimTrailingPeriod(photoFailureMessage)}。部分變更可能已儲存，請重新整理後再試。',
      );
    }

    final failedDeletes = <StopPhoto>[];
    for (final photo in _photosToDelete) {
      try {
        await _photoService.deletePhoto(photo);
      } catch (error, stackTrace) {
        DiagnosticLog.instance.markFailed();
        DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
        if (await SessionExpiryHandler.signOutIfSessionExpired(error)) {
          rethrow;
        }
        failedDeletes.add(photo);
      }
    }

    final optimisticPhotos = [..._existingPhotos, ...uploadedPhotos];
    if (failedDeletes.isEmpty) {
      _tripStore.updateStopPhotos(
        tripId: widget.tripId,
        dayId: savedDayId,
        stopId: savedStopId,
        photos: optimisticPhotos,
      );
      return _isEditMode ? '已更新地點' : '已新增地點';
    }

    final syncedPhotos = await _fetchSyncedPhotosOrFallback(
      stopId: savedStopId,
      fallbackPhotos: [...optimisticPhotos, ...failedDeletes],
    );
    _tripStore.updateStopPhotos(
      tripId: widget.tripId,
      dayId: savedDayId,
      stopId: savedStopId,
      photos: syncedPhotos,
    );
    return '地點已儲存，但部分照片刪除失敗，請再試一次。';
  }

  Future<void> _cleanupUploadedPhotos(
    List<StopPhoto> uploadedPhotos, {
    bool handleSessionExpiry = true,
  }) async {
    for (final photo in uploadedPhotos) {
      try {
        await _photoService.deletePhoto(photo);
      } catch (error, stackTrace) {
        DiagnosticLog.instance.markFailed();
        DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
        if (handleSessionExpiry) {
          await SessionExpiryHandler.signOutIfSessionExpired(error);
        }
      }
    }
  }

  Future<bool> _rollbackStopAfterPhotoFailure({
    required StopItem? originalStop,
    required StopItem savedStop,
    String? dayId,
  }) async {
    return DiagnosticLog.instance.trace('還原地點變更', () async {
      try {
        if (_isEditMode) {
          final originalStopId = originalStop?.id;
          if (originalStop == null || originalStopId == null) {
            return false;
          }

          await _tripStore.updateStop(
            tripId: widget.tripId,
            dayId: dayId ?? widget.dayId,
            stop: originalStop,
            targetDayId: widget.dayId,
            restoreSortOrder: originalStop.sortOrder,
          );
          _tripStore.updateStopPhotos(
            tripId: widget.tripId,
            dayId: widget.dayId,
            stopId: originalStopId,
            photos: originalStop.photos,
          );
          return true;
        }

        final savedStopId = savedStop.id;
        if (savedStopId == null) {
          return false;
        }

        return _tripStore.deleteStop(
          tripId: widget.tripId,
          dayId: dayId ?? widget.dayId,
          stopId: savedStopId,
        );
      } catch (error, stackTrace) {
        DiagnosticLog.instance.error('還原失敗', error, stackTrace);
        return false;
      }
    });
  }

  Future<List<StopPhoto>> _fetchSyncedPhotosOrFallback({
    required String stopId,
    required List<StopPhoto> fallbackPhotos,
  }) async {
    try {
      return await _photoService.fetchPhotosForStop(stopId);
    } catch (error, stackTrace) {
      DiagnosticLog.instance.markFailed();
      DiagnosticLog.instance.error('地點與照片處理', error, stackTrace);
      if (await SessionExpiryHandler.signOutIfSessionExpired(error)) {
        rethrow;
      }
      return fallbackPhotos;
    }
  }

  String? _validateOptionalUrl(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      return '請輸入有效的網址';
    }

    return null;
  }

  String? _cleanOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  TimeOfDay? _parseTime(String raw) {
    if (raw.isEmpty) {
      return null;
    }

    final parts = raw.split(':');
    if (parts.length != 2) {
      return null;
    }

    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) {
      return null;
    }

    return TimeOfDay(hour: hour, minute: minute);
  }

  String _formatTime(TimeOfDay value) {
    final hour = value.hour.toString().padLeft(2, '0');
    final minute = value.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _trimTrailingPeriod(String message) {
    if (message.endsWith('。')) {
      return message.substring(0, message.length - 1);
    }
    return message;
  }
}

class _ParkingSpotFields extends StatelessWidget {
  const _ParkingSpotFields({
    super.key,
    required this.draft,
    required this.index,
    required this.isSaving,
    required this.onRemove,
  });

  final _ParkingSpotDraft draft;
  final int index;
  final bool isSaving;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAFD),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '停車場 ${index + 1}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '移除停車場',
                onPressed: isSaving ? null : onRemove,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: draft.nameController,
            enabled: !isSaving,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: '停車場名稱'),
            validator: _ParkingSpotDraft.validateName,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: draft.mapUrlController,
            enabled: !isSaving,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '停車場地圖連結'),
            validator: _ParkingSpotDraft.validateMapUrl,
          ),
        ],
      ),
    );
  }
}

class _ParkingSpotDraft {
  _ParkingSpotDraft({
    required this.id,
    required this.nameController,
    required this.mapUrlController,
  });

  factory _ParkingSpotDraft.empty() {
    return _ParkingSpotDraft(
      id: null,
      nameController: TextEditingController(),
      mapUrlController: TextEditingController(),
    );
  }

  factory _ParkingSpotDraft.fromParkingSpot(ParkingSpot parkingSpot) {
    return _ParkingSpotDraft(
      id: parkingSpot.id,
      nameController: TextEditingController(text: parkingSpot.name),
      mapUrlController: TextEditingController(text: parkingSpot.mapUrl),
    );
  }

  final String? id;
  final TextEditingController nameController;
  final TextEditingController mapUrlController;

  bool get isValid =>
      validateName(nameController.text) == null &&
      validateMapUrl(mapUrlController.text) == null;

  static String? validateName(String? value) =>
      value == null || value.trim().isEmpty ? '請輸入停車場名稱' : null;

  static String? validateMapUrl(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return '請輸入停車場地圖連結';
    final uri = Uri.tryParse(trimmed);
    return uri == null || !uri.hasScheme || !uri.hasAuthority
        ? '請輸入有效的網址'
        : null;
  }

  ParkingSpot toParkingSpot(int index) {
    return ParkingSpot(
      id: id,
      name: nameController.text.trim(),
      mapUrl: mapUrlController.text.trim(),
      sortOrder: index,
    );
  }

  void dispose() {
    nameController.dispose();
    mapUrlController.dispose();
  }
}

/// Holds the raw bytes of a photo that has been picked but not yet uploaded.
class _PendingPhoto {
  const _PendingPhoto({required this.bytes});
  final Uint8List bytes;
}

/// A 90×90 rounded thumbnail with a delete overlay.
class _PhotoThumbnail extends StatelessWidget {
  const _PhotoThumbnail({super.key, required this.image, this.onDelete});

  final Widget image;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(width: 90, height: 90, child: image),
          ),
          if (onDelete != null)
            Positioned(
              top: 2,
              right: 2,
              child: GestureDetector(
                onTap: onDelete,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.all(2),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
