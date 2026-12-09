import 'package:trip_planner_app/features/offline/offline_download_dialog.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/itinerary_import_flow.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/initial_day_tab_index.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/invite_link_panel.dart';
import 'package:go_router/go_router.dart';
import 'package:trip_planner_app/core/supabase/supabase_error_formatter.dart';
import 'package:trip_planner_app/core/theme/app_theme.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/day_tab.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/stop_candidate_screen.dart';
import 'package:trip_planner_app/features/trips/data/invite_member_result.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';
import 'package:trip_planner_app/features/trips/data/trip_store.dart';
import 'package:trip_planner_app/features/trips/presentation/edit_trip_sheet.dart';

class TripDetailScreen extends StatefulWidget {
  const TripDetailScreen({
    super.key,
    required this.tripId,
    this.initialDayId,
    this.loadArchivedTrip = false,
    this.tripStore,
  });

  final String tripId;
  final String? initialDayId;
  final bool loadArchivedTrip;

  /// Optional store override for isolated widget tests.
  final TripStore? tripStore;

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen>
    with TickerProviderStateMixin {
  static const double _tabBarHeaderHeight = 56;

  String _dayTabLabel(TripDay day) {
    final label = '${day.label} · ${day.dateLabel}';
    final date = day.date;
    if (date == null) return label;
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return '$label (${weekdays[date.weekday - 1]})';
  }

  late TabController _tabController;
  late TripStore _tripStore;
  bool _hasSelectedInitialDay = false;
  bool _hideFloatingActionButton = false;
  bool _isExporting = false;

  // Cached trip reference – rebuilt only when this specific trip changes.
  TripSummary? _currentTrip;
  bool _isStoreLoading = false;
  Object? _storeLoadError;

  @override
  void initState() {
    super.initState();
    _tripStore = widget.tripStore ?? TripStore.instance;
    _currentTrip = _tripStore.findById(widget.tripId);
    _isStoreLoading = _isRelevantStoreLoading;
    _storeLoadError = _relevantLoadError;
    final initialDayCount = _currentTrip == null || _currentTrip!.days.isEmpty
        ? 1
        : _currentTrip!.days.length;
    _hasSelectedInitialDay = _currentTrip?.days.isNotEmpty ?? false;
    _tabController = TabController(
      length: initialDayCount,
      vsync: this,
      initialIndex: _initialDayIndex(_currentTrip?.days ?? []),
    );
    _tabController.addListener(_handleTabChanged);
    _tripStore.addListener(_handleStoreChanged);
    if (widget.loadArchivedTrip) {
      _tripStore.ensureArchivedTripsLoaded();
    } else {
      _tripStore.ensureLoaded();
    }
  }

  int _initialDayIndex(List<TripDay> days) {
    final requestedIndex = days.indexWhere((day) => day.id == widget.initialDayId);
    return requestedIndex >= 0 ? requestedIndex : initialDayTabIndex(days, DateTime.now());
  }

  @override
  void didUpdateWidget(covariant TripDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextStore = widget.tripStore ?? TripStore.instance;
    final storeChanged = !identical(_tripStore, nextStore);
    if (oldWidget.initialDayId != widget.initialDayId && !storeChanged &&
        oldWidget.tripId == widget.tripId &&
        oldWidget.loadArchivedTrip == widget.loadArchivedTrip) {
      final index = _currentTrip?.days.indexWhere((day) => day.id == widget.initialDayId) ?? -1;
      if (index >= 0) _tabController.animateTo(index);
      return;
    }
    if (oldWidget.tripId == widget.tripId &&
        oldWidget.loadArchivedTrip == widget.loadArchivedTrip &&
        !storeChanged) {
      return;
    }
    if (storeChanged) {
      _tripStore.removeListener(_handleStoreChanged);
      _tripStore = nextStore;
      _tripStore.addListener(_handleStoreChanged);
    }
    _hasSelectedInitialDay = false;
    _currentTrip = _tripStore.findById(widget.tripId);
    _isStoreLoading = _isRelevantStoreLoading;
    _storeLoadError = _relevantLoadError;
    _syncTabController(_currentTrip?.days ?? []);
    if (widget.loadArchivedTrip) {
      _tripStore.ensureArchivedTripsLoaded();
    } else {
      _tripStore.ensureLoaded();
    }
  }

  @override
  void dispose() {
    _tripStore.removeListener(_handleStoreChanged);
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  /// Called on every TripStore notification.  Rebuilds only when the trip
  /// that belongs to this screen changes, avoiding unnecessary redraws caused
  /// by mutations to other trips in the store.
  void _handleStoreChanged() {
    if (!mounted) return;
    final newTrip = _tripStore.findById(widget.tripId);
    final newLoading = _isRelevantStoreLoading;
    final newError = _relevantLoadError;
    if (identical(_currentTrip, newTrip) &&
        _isStoreLoading == newLoading &&
        identical(_storeLoadError, newError)) {
      return;
    }
    setState(() {
      _currentTrip = newTrip;
      _isStoreLoading = newLoading;
      _storeLoadError = newError;
      if (newTrip != null) {
        _syncTabController(newTrip.days);
      }
    });
  }

  bool get _isRelevantStoreLoading => widget.loadArchivedTrip
      ? _tripStore.isLoadingArchived
      : _tripStore.isLoading;

  Object? get _relevantLoadError => widget.loadArchivedTrip
      ? _tripStore.archivedLoadError
      : _tripStore.loadError;

  void _syncTabController(List<TripDay> days) {
    final nextLength = days.isEmpty ? 1 : days.length;
    final shouldSelectInitialDay = !_hasSelectedInitialDay && days.isNotEmpty;
    final nextIndex = shouldSelectInitialDay
        ? _initialDayIndex(days)
        : _tabController.index.clamp(0, nextLength - 1);
    if (shouldSelectInitialDay) _hasSelectedInitialDay = true;
    if (_tabController.length == nextLength) {
      if (shouldSelectInitialDay) _tabController.index = nextIndex;
      return;
    }

    final previousController = _tabController;
    previousController.removeListener(_handleTabChanged);
    _tabController = TabController(
      length: nextLength,
      vsync: this,
      initialIndex: nextIndex,
    );
    _tabController.addListener(_handleTabChanged);
    previousController.dispose();
    _hideFloatingActionButton = false;
  }

  void _handleTabChanged() {
    if (!mounted || _tabController.indexIsChanging) {
      return;
    }

    setState(() {
      _hideFloatingActionButton = false;
    });
  }

  void _handleBottomAddButtonVisibilityChanged(bool isVisible) {
    if (_hideFloatingActionButton == isVisible || !mounted) {
      return;
    }

    setState(() {
      _hideFloatingActionButton = isVisible;
    });
  }

  @override
  Widget build(BuildContext context) {
    final trip = _currentTrip;
    if (_isStoreLoading && trip == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (trip == null && widget.loadArchivedTrip && _storeLoadError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('封存旅程載入失敗'),
                const SizedBox(height: 8),
                Text(SupabaseErrorFormatter.userMessage(_storeLoadError!)),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () =>
                      _tripStore.ensureArchivedTripsLoaded(force: true),
                  child: const Text('重新載入'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (trip == null) {
      return const Scaffold(body: Center(child: Text('找不到旅程')));
    }

    final isReadOnly = trip.isReadOnly;
    final tripColor = colorFromHex(trip.color);
    final tripColorSoft = tintColor(tripColor, amount: 0.84);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      floatingActionButton: isReadOnly ||
              trip.days.isEmpty ||
              _hideFloatingActionButton
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                final currentDay = trip
                    .days[_tabController.index.clamp(0, trip.days.length - 1)];
                context.push(
                  '/trips/${trip.id}/days/${currentDay.id}/stops/new',
                );
              },
              backgroundColor: tripColor,
              foregroundColor: onAccentColor(tripColor),
              icon: const Icon(Icons.add_rounded),
              label: const Text('新增地點'),
            ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tintColor(tripColor, amount: 0.94), tripColorSoft],
          ),
        ),
        child: SafeArea(
          child: NestedScrollView(
            headerSliverBuilder: (context, innerBoxIsScrolled) => [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    _TripHeader(
                      trip: trip,
                      tripColor: tripColor,
                      onBackPressed: () => context.go(
                        trip.isArchived ? '/trips/archived' : '/trips',
                      ),
                      onActionSelected: (action) =>
                          _handleAction(context, trip, action),
                    ),
                    _TripSummaryCard(
                      trip: trip,
                      tripColor: tripColor,
                      onInviteMember: () =>
                          _showInviteMemberSheet(context, trip),
                    ),
                  ],
                ),
              ),
              if (trip.days.isNotEmpty)
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _TripDayTabBarHeaderDelegate(
                    height: _tabBarHeaderHeight,
                    child: Container(
                      color: tintColor(tripColor, amount: 0.9),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.centerLeft,
                      child: TabBar(
                        controller: _tabController,
                        labelColor: shadeColor(tripColor, amount: 0.16),
                        unselectedLabelColor: AppColors.muted,
                        indicatorColor: tripColor,
                        isScrollable: true,
                        tabs: [
                          for (final day in trip.days)
                            Tab(text: _dayTabLabel(day)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
            body: trip.days.isEmpty
                ? const Center(child: Text('尚未建立行程日'))
                : TabBarView(
                    controller: _tabController,
                    children: [
                      for (var index = 0; index < trip.days.length; index += 1)
                        DayTab(
                          tripId: trip.id,
                          day: trip.days[index],
                          tripColor: trip.color,
                          isReadOnly: isReadOnly,
                          isArchived: trip.isArchived,
                          isActive: index == _tabController.index,
                          onAddButtonVisibilityChanged:
                              _handleBottomAddButtonVisibilityChanged,
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    TripSummary trip,
    _TripDetailAction action,
  ) async {
    switch (action) {
      case _TripDetailAction.stopCandidates:
        final dayId = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (_) => StopCandidateScreen(trip: trip)),
        );
        if (dayId == null || !mounted || trip.id != widget.tripId) return;
        final refreshed = await _tripStore.refreshTripAfterWrite(trip.id);
        if (!mounted || !context.mounted || trip.id != widget.tripId) return;
        if (!refreshed) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已排入地點，但未能更新畫面。請重新開啟旅程。')),
          );
        }
        final index =
            _currentTrip?.days.indexWhere((day) => day.id == dayId) ?? -1;
        if (index >= 0) _tabController.animateTo(index);
        return;
      case _TripDetailAction.downloadOffline:
        await showOfflineDownload(context, trip.id);
        return;
      case _TripDetailAction.deleteTrip:
        await _deleteTrip(context, trip);
        return;
      case _TripDetailAction.leaveTrip:
        await _leaveTrip(context, trip);
        return;
      case _TripDetailAction.importItinerary:
        if (trip.canEdit && context.mounted) {
          await showItineraryImport(
            context,
            tripId: trip.id,
            store: _tripStore,
          );
        }
        return;
      case _TripDetailAction.exportItinerary:
        await _exportItinerary(context, trip);
        return;
      case _TripDetailAction.editTrip:
        await _editTrip(context, trip);
        return;
      case _TripDetailAction.manageMembers:
        if (context.mounted) {
          context.push('/trips/${trip.id}/members');
        }
        return;
      case _TripDetailAction.archiveTrip:
        await _confirmSetArchived(context, trip, true);
        return;
      case _TripDetailAction.restoreTrip:
        await _confirmSetArchived(context, trip, false);
        return;
    }
  }

  Future<void> _exportItinerary(BuildContext context, TripSummary trip) async {
    if (_isExporting || !trip.canEdit) return;
    _isExporting = true;
    try {
      final agreed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('匯出行程 JSON'),
          content: const Text(
            '檔案包含旅程名稱、日期、景點、備註和地圖連結。'
            '分享給 AI 或其他人之前，請先確認內容沒有私人資訊。'
            'Trip App 不會自動上傳檔案。'
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('下載 JSON'),
            ),
          ],
        ),
      );
      if (agreed != true || !context.mounted || widget.tripId != trip.id) return;

      final exported = await _tripStore.exportItinerary(trip.id);
      if (!context.mounted || widget.tripId != trip.id) return;
      if (exported == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('無法匯出：旅程已封存或你沒有編輯權限。')),
        );
        return;
      }
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '儲存行程 JSON',
        fileName: exported.fileName,
        bytes: exported.bytes,
      );
      if (!context.mounted || (!kIsWeb && path == null)) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(kIsWeb ? '已開始下載 JSON' : '已儲存行程 JSON')),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('無法匯出行程。請確認網路連線及編輯權限後再試。')),
      );
    } finally {
      _isExporting = false;
    }
  }

  Future<void> _confirmSetArchived(
    BuildContext context,
    TripSummary trip,
    bool isArchived,
  ) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(isArchived ? '封存旅程？' : '還原旅程？'),
            content: Text(isArchived
                ? '封存後，所有成員只能從封存頁查看此旅程，且無法編輯。'
                : '還原後，旅程會重新出現在一般列表。'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(isArchived ? '確認封存' : '確認還原')),
            ],
          ),
        ) ??
        false;
    if (!context.mounted || !confirmed) return;

    bool updated;
    try {
      updated = await _tripStore.setTripArchived(trip.id, isArchived);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(SupabaseErrorFormatter.userMessage(error))),
      );
      return;
    }
    if (!context.mounted) return;
    if (updated) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isArchived ? '已封存旅程' : '已還原旅程')),
      );
      context.go(isArchived ? '/trips/archived' : '/trips');
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('操作失敗，請稍後再試')));
    }
  }

  Future<void> _editTrip(BuildContext context, TripSummary trip) async {
    if (!trip.canEdit) return;
    if (trip.resolvedStartDate == null || trip.resolvedEndDate == null) {
      await _tripStore.reloadTrips();
      if (!context.mounted) return;
      trip = _tripStore.findById(trip.id) ?? trip;
    }
    if (!context.mounted) return;
    if (trip.resolvedStartDate == null || trip.resolvedEndDate == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('無法取得旅程日期，請重新整理後再試。')));
      return;
    }
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        builder: (_) => EditTripSheet(trip: trip, store: _tripStore));
  }

  Future<void> _deleteTrip(BuildContext context, TripSummary trip) async {
    final shouldDelete = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('刪除旅程？'),
            content: Text('此動作無法復原，${trip.title} 的所有行程資料都會刪除。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                ),
                child: const Text('確認刪除'),
              ),
            ],
          ),
        ) ??
        false;

    if (!context.mounted || !shouldDelete) {
      return;
    }

    final deleted = await _tripStore.deleteTrip(trip.id);
    if (!context.mounted) {
      return;
    }

    if (deleted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已刪除旅程：${trip.title}')));
      context.go('/trips');
      return;
    }

    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('刪除旅程失敗')));
  }

  Future<void> _leaveTrip(BuildContext context, TripSummary trip) async {
    final shouldLeave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('退出分享旅程？'),
            content: Text('退出後，${trip.title} 將從分享列表移除。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('確認退出'),
              ),
            ],
          ),
        ) ??
        false;

    if (!context.mounted || !shouldLeave) {
      return;
    }

    bool left;
    try {
      left = await _tripStore.leaveSharedTrip(trip.id);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(SupabaseErrorFormatter.userMessage(error))),
      );
      return;
    }
    if (!context.mounted) {
      return;
    }

    if (left) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已退出旅程：${trip.title}')));
      context.go('/trips');
      return;
    }

    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('退出旅程失敗')));
  }

  Future<void> _showInviteMemberSheet(
      BuildContext context, TripSummary trip) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _InviteMemberSheet(tripId: trip.id),
    );
  }
}

enum _TripDetailAction {
  downloadOffline,
  archiveTrip,
  restoreTrip,
  deleteTrip,
  leaveTrip,
  editTrip,
  manageMembers,
  exportItinerary,
  importItinerary,
  stopCandidates,
}

class _TripHeader extends StatelessWidget {
  const _TripHeader({
    required this.trip,
    required this.tripColor,
    required this.onBackPressed,
    required this.onActionSelected,
  });

  final TripSummary trip;
  final Color tripColor;
  final VoidCallback onBackPressed;
  final ValueChanged<_TripDetailAction> onActionSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: onBackPressed,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          Expanded(
            child: Text(
              trip.title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: shadeColor(tripColor, amount: 0.2),
                  ),
            ),
          ),
          _buildMenu(context),
        ],
      ),
    );
  }

  static const _offlineMenuItem = PopupMenuItem(
    value: _TripDetailAction.downloadOffline,
    child: Text('下載供離線查看'),
  );

  static const _candidateMenuItem = PopupMenuItem(
    value: _TripDetailAction.stopCandidates,
    child: Text('候選地點'),
  );

  Widget _buildMenu(BuildContext context) {
    if (trip.isArchived) {
      if (trip.role != TripRole.owner) {
        return PopupMenuButton<_TripDetailAction>(
          tooltip: '旅程操作',
          onSelected: onActionSelected,
          itemBuilder: (context) => const [
            _candidateMenuItem,
            _offlineMenuItem,
            PopupMenuItem(
              value: _TripDetailAction.leaveTrip,
              child: Text('退出旅程'),
            ),
          ],
          child: const Chip(label: Text('已封存')),
        );
      }
      return PopupMenuButton<_TripDetailAction>(
        tooltip: '旅程操作',
        onSelected: onActionSelected,
        itemBuilder: (context) => const [
          _candidateMenuItem,
          _offlineMenuItem,
          PopupMenuItem(
            value: _TripDetailAction.restoreTrip,
            child: Text('還原旅程'),
          ),
        ],
        icon: const Icon(Icons.more_vert_rounded),
      );
    }
    // Owner: can manage members, edit trip details, archive and delete.
    if (trip.role == TripRole.owner) {
      return PopupMenuButton<_TripDetailAction>(
        tooltip: '旅程操作',
        onSelected: onActionSelected,
        itemBuilder: (context) => const [
          _candidateMenuItem,
          _offlineMenuItem,
          PopupMenuItem(
            value: _TripDetailAction.manageMembers,
            child: Text('成員管理'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.editTrip,
            child: Text('編輯旅程'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.exportItinerary,
            child: Text('匯出行程 JSON'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.importItinerary,
            child: Text('匯入行程 JSON'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.archiveTrip,
            child: Text('封存旅程'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.deleteTrip,
            child: Text('刪除旅程'),
          ),
        ],
        icon: const Icon(Icons.more_vert_rounded),
      );
    }

    // Editor guest: can edit trip details and leave.
    if (trip.permission == TripPermission.editor) {
      return PopupMenuButton<_TripDetailAction>(
        tooltip: '旅程操作',
        onSelected: onActionSelected,
        itemBuilder: (context) => const [
          _candidateMenuItem,
          _offlineMenuItem,
          PopupMenuItem(
            value: _TripDetailAction.editTrip,
            child: Text('編輯旅程'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.exportItinerary,
            child: Text('匯出行程 JSON'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.importItinerary,
            child: Text('匯入行程 JSON'),
          ),
          PopupMenuItem(
            value: _TripDetailAction.leaveTrip,
            child: Text('退出旅程'),
          ),
        ],
        icon: const Icon(Icons.more_vert_rounded),
      );
    }

    // Viewer guest: can only leave
    return PopupMenuButton<_TripDetailAction>(
      tooltip: '旅程操作',
      onSelected: onActionSelected,
      itemBuilder: (context) => const [
        _candidateMenuItem,
        _offlineMenuItem,
        PopupMenuItem(
          value: _TripDetailAction.leaveTrip,
          child: Text('退出旅程'),
        ),
      ],
      child: const Chip(label: Text('僅限查看')),
    );
  }
}

class _TripSummaryCard extends StatelessWidget {
  const _TripSummaryCard({
    required this.trip,
    required this.tripColor,
    required this.onInviteMember,
  });

  final TripSummary trip;
  final Color tripColor;
  final VoidCallback onInviteMember;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tintColor(tripColor, amount: 0.97),
              tintColor(tripColor, amount: 0.84),
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: tintColor(tripColor, amount: 0.9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                trip.dateRange,
                style: TextStyle(
                  color: shadeColor(tripColor, amount: 0.2),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('旅程摘要', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 10),
            Text(
              trip.isArchived
                  ? '此旅程已封存，僅供瀏覽；編輯與邀請均已暫停。'
                  : switch (trip.role) {
                      TripRole.owner => '你是旅程擁有者，可新增、編輯、刪除與排序地點。',
                      TripRole.guest => trip.permission == TripPermission.editor
                          ? '協作模式，可新增、編輯、刪除行程地點與修改旅程資料。'
                          : '你目前僅限查看此旅程，可瀏覽行程與地點資訊。',
                    },
            ),
            if (!trip.isArchived && trip.role == TripRole.owner) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onInviteMember,
                icon: const Icon(Icons.person_add_rounded),
                label: const Text('邀請成員'),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _MiniStat(value: '${trip.days.length}', label: '天數'),
                _MiniStat(value: '${trip.stopCount}', label: '地點'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TripDayTabBarHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _TripDayTabBarHeaderDelegate({
    required this.height,
    required this.child,
  });

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  bool shouldRebuild(covariant _TripDayTabBarHeaderDelegate oldDelegate) {
    return oldDelegate.height != height || oldDelegate.child != child;
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.76),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(label),
          ],
        ),
      ),
    );
  }
}

class _InviteMemberSheet extends StatefulWidget {
  const _InviteMemberSheet({required this.tripId});

  final String tripId;

  @override
  State<_InviteMemberSheet> createState() => _InviteMemberSheetState();
}

class _InviteMemberSheetState extends State<_InviteMemberSheet> {
  bool _linkMode = false;
  bool _hasOpenedLinks = false;
  final TextEditingController _emailController = TextEditingController();
  TripPermission _selectedPermission = TripPermission.editor;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        decoration: const BoxDecoration(
          color: Color(0xFFF6FAFF),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('邀請成員', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Email')),
                  ButtonSegment(value: true, label: Text('分享連結'))
                ],
                selected: {
                  _linkMode
                },
                onSelectionChanged: _isSubmitting
                    ? null
                    : (values) => setState(() {
                          _linkMode = values.first;
                          _hasOpenedLinks |= _linkMode;
                        })),
            if (_hasOpenedLinks)
              Visibility(
                  visible: _linkMode,
                  maintainState: true,
                  child: InviteLinkPanel(tripId: widget.tripId)),
            if (!_linkMode) ...[
              const SizedBox(height: 8),
              const Text('輸入對方的 Email 地址邀請加入行程。'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 16, color: Colors.orange.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '提醒：對方須先登入本應用程式以建立帳號',
                      style: TextStyle(
                          fontSize: 13, color: Colors.orange.shade800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '對方的 Email',
                  hintText: '例如 someone@example.com',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              Text('權限', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<TripPermission>(
                segments: const [
                  ButtonSegment(
                    value: TripPermission.editor,
                    label: Text('可編輯'),
                    icon: Icon(Icons.edit_outlined),
                  ),
                  ButtonSegment(
                    value: TripPermission.viewer,
                    label: Text('僅限查看'),
                    icon: Icon(Icons.visibility_outlined),
                  ),
                ],
                selected: {_selectedPermission},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    setState(() => _selectedPermission = selection.first);
                  }
                },
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _isSubmitting ? null : _submit,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50)),
                child: Text(_isSubmitting ? '邀請中...' : '傳送邀請'),
              ),
            ],
          ],
        )),
      ),
    );
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final messenger = ScaffoldMessenger.of(context);

    if (email.isEmpty) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('請輸入對方的 Email')));
      return;
    }
    if (!email.contains('@')) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('請輸入有效的 Email 格式')));
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final result = await TripStore.instance
          .inviteMemberByEmail(widget.tripId, email, _selectedPermission);
      if (!mounted) return;

      switch (result.status) {
        case InviteMemberStatus.success:
          Navigator.of(context).pop();
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(SnackBar(content: Text('已成功邀請 $email 加入行程')));
          return;
        case InviteMemberStatus.userNotFound:
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(const SnackBar(
            content: Text('找不到此帳號，請確認對方已登入過本應用程式'),
          ));
          return;
        case InviteMemberStatus.alreadyMember:
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(const SnackBar(content: Text('這位成員已在行程中')));
          return;
        case InviteMemberStatus.cannotInviteSelf:
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(const SnackBar(content: Text('無法邀請自己')));
          return;
        case InviteMemberStatus.notOwner:
        case InviteMemberStatus.invalidPermission:
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(const SnackBar(content: Text('邀請失敗，請稍後再試')));
          return;
      }
    } catch (error) {
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text(SupabaseErrorFormatter.userMessage(error))),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }
}
