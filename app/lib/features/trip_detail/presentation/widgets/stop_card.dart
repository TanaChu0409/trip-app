import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:trip_planner_app/core/theme/app_theme.dart';
import 'package:trip_planner_app/features/trip_detail/presentation/widgets/stop_photo_image.dart';
import 'package:trip_planner_app/features/trips/data/models/trip_model.dart';

class StopCard extends StatelessWidget {
  const StopCard({
    super.key,
    required this.stop,
    required this.tripColor,
    required this.isReadOnly,
    this.isArchived = false,
    this.onTap,
    this.trailing,
  });

  final StopItem stop;
  final String? tripColor;
  final bool isReadOnly;
  final bool isArchived;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final reservation = stop.reservation;
    final bookingUri = StopReservation.webUri(reservation?.url);
    final accentColor = colorFromHex(stop.color ?? tripColor);
    final accentSoft = tintColor(
      accentColor,
      amount: stop.color == null ? 0.94 : 0.9,
    );
    final accentStrong = shadeColor(accentColor, amount: 0.18);
    final cardColor =
        stop.isHighlight ? tintColor(accentColor, amount: 0.82) : accentSoft;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 68,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              stop.timeLabel ?? '未排定',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: accentStrong,
              ),
            ),
          ),
        ),
        Expanded(
          child: Card(
            color: cardColor,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          margin: const EdgeInsets.only(top: 6),
                          decoration: BoxDecoration(
                            color: accentColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: accentColor.withValues(alpha: 0.24),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            stop.title,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(color: accentStrong),
                          ),
                        ),
                        if (stop.badge != null) ...[
                          const SizedBox(width: 8),
                          Chip(
                            backgroundColor:
                                tintColor(accentColor, amount: 0.86),
                            labelStyle: TextStyle(
                              color: accentStrong,
                              fontWeight: FontWeight.w700,
                            ),
                            label: Text(stop.badge!),
                          ),
                        ],
                        if (trailing != null) ...[
                          const SizedBox(width: 8),
                          trailing!,
                        ],
                      ],
                    ),
                    if (reservation != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '需準時 · ${reservation.localTime}（當地時間）',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      if (reservation.meeting case final String meeting)
                        Text('集合：$meeting'),
                      if (reservation.address case final String address)
                        SelectableText('集合地址：$address'),
                      if (bookingUri != null)
                        TextButton.icon(
                          onPressed: () => _openMap(
                            context,
                            bookingUri.toString(),
                            failureMessage: '無法開啟訂位連結',
                          ),
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('開啟訂位連結'),
                        ),
                    ],
                    if (stop.note != null) ...[
                      const SizedBox(height: 8),
                      Text(stop.note!),
                    ],
                    // ── Photo strip ─────────────────────────────────────────
                    if (stop.photos.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 80,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: stop.photos.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 6),
                          itemBuilder: (context, index) {
                            final photo = stop.photos[index];
                            return GestureDetector(
                              onTap: () => _showPhotoPreview(
                                  context, stop.photos, index),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: StopPhotoImage(
                                  photo: photo,
                                  imageBuilder: (context, imageUrl) =>
                                      Image.network(
                                    imageUrl,
                                    width: 80,
                                    height: 80,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      width: 80,
                                      height: 80,
                                      color: Colors.grey.shade200,
                                      child: const Icon(Icons.broken_image,
                                          color: Colors.grey),
                                    ),
                                  ),
                                  errorBuilder: (context, _) => Container(
                                    width: 80,
                                    height: 80,
                                    color: Colors.grey.shade200,
                                    child: const Icon(Icons.broken_image,
                                        color: Colors.grey),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (stop.mapUrl?.trim().isNotEmpty ?? false) ...[
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: () => _openMap(context, stop.mapUrl!),
                        icon: const Icon(Icons.map_outlined),
                        label: const Text('開啟地圖'),
                      ),
                    ],
                    if (stop.parkingSpots.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Text(
                        '附近停車場',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final parking in stop.parkingSpots) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: accentColor.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  parking.name,
                                  style: const TextStyle(
                                    color: AppColors.text,
                                  ),
                                ),
                              ),
                              if (parking.mapUrl.trim().isNotEmpty)
                                TextButton(
                                  onPressed: () =>
                                      _openMap(context, parking.mapUrl),
                                  child: const Text('導航'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 8),
                    Text(
                      isArchived
                          ? '此旅程已封存，僅供瀏覽。'
                          : isReadOnly
                              ? '此旅程僅限查看，可瀏覽地點資訊。'
                              : '點擊可編輯，長按拖曳可調整順序。',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openMap(
    BuildContext context,
    String url, {
    String failureMessage = '無法開啟地圖連結',
  }) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url.trim()),
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {
      // Show the same actionable feedback for invalid URLs and launch errors.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(failureMessage)),
    );
  }

  void _showPhotoPreview(
      BuildContext context, List<StopPhoto> photos, int initialIndex) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => _PhotoPreviewDialog(
        photos: photos,
        initialIndex: initialIndex,
      ),
    );
  }
}

// ── Photo preview dialog ───────────────────────────────────────────────────

class _PhotoPreviewDialog extends StatefulWidget {
  const _PhotoPreviewDialog({
    required this.photos,
    required this.initialIndex,
  });

  final List<StopPhoto> photos;
  final int initialIndex;

  @override
  State<_PhotoPreviewDialog> createState() => _PhotoPreviewDialogState();
}

class _PhotoPreviewDialogState extends State<_PhotoPreviewDialog> {
  late final PageController _pageController;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.transparent,
      child: Stack(
        children: [
          // Photo pager
          PageView.builder(
            controller: _pageController,
            itemCount: widget.photos.length,
            onPageChanged: (index) => setState(() => _currentIndex = index),
            itemBuilder: (context, index) {
              return InteractiveViewer(
                maxScale: 4.0,
                child: Center(
                  child: StopPhotoImage(
                    photo: widget.photos[index],
                    imageBuilder: (context, imageUrl) => Image.network(
                      imageUrl,
                      fit: BoxFit.contain,
                      loadingBuilder: (_, child, progress) {
                        if (progress == null) return child;
                        return const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        );
                      },
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.broken_image,
                        color: Colors.white54,
                        size: 64,
                      ),
                    ),
                    loadingBuilder: (context) => const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                    errorBuilder: (context, _) => const Icon(
                      Icons.broken_image,
                      color: Colors.white54,
                      size: 64,
                    ),
                  ),
                ),
              );
            },
          ),
          // Close button
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 12,
            child: IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded,
                  color: Colors.white, size: 28),
              style: IconButton.styleFrom(
                backgroundColor: Colors.black38,
              ),
            ),
          ),
          // Page indicator
          if (widget.photos.length > 1)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 24,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < widget.photos.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _currentIndex ? 16 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color:
                            i == _currentIndex ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
