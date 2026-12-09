import 'stop_transition.dart';

enum TripRole { owner, guest }

enum TripPermission { editor, viewer }

TripPermission tripPermissionFromBackend(String? value) {
  switch (value) {
    case 'editor':
      return TripPermission.editor;
    case 'viewer':
      return TripPermission.viewer;
    default:
      return TripPermission.editor;
  }
}

class StopPhoto {
  const StopPhoto({
    this.id,
    required this.storagePath,
    required this.url,
    this.signedUrlExpiresAt,
    this.sortOrder = 0,
  });

  final String? id;
  final String storagePath;
  final String url;
  final DateTime? signedUrlExpiresAt;
  final int sortOrder;

  bool get hasDisplayUrl => url.isNotEmpty;

  bool needsUrlRefresh({
    DateTime? now,
    Duration tolerance = const Duration(minutes: 1),
  }) {
    if (!hasDisplayUrl) {
      return true;
    }

    final expiresAt = signedUrlExpiresAt;
    if (expiresAt == null) {
      return false;
    }

    final effectiveNow = now ?? DateTime.now();
    return !expiresAt.isAfter(effectiveNow.add(tolerance));
  }

  StopPhoto copyWith({
    String? id,
    String? storagePath,
    String? url,
    DateTime? signedUrlExpiresAt,
    int? sortOrder,
  }) {
    return StopPhoto(
      id: id ?? this.id,
      storagePath: storagePath ?? this.storagePath,
      url: url ?? this.url,
      signedUrlExpiresAt: signedUrlExpiresAt ?? this.signedUrlExpiresAt,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  factory StopPhoto.fromJson(
    Map<String, dynamic> json, {
    required String publicUrl,
    DateTime? signedUrlExpiresAt,
  }) {
    return StopPhoto(
      id: json['id'] as String?,
      storagePath: json['storage_path'] as String? ?? '',
      url: publicUrl,
      signedUrlExpiresAt: signedUrlExpiresAt,
      sortOrder: json['sort_order'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toCacheJson() {
    return {
      if (id != null) 'id': id,
      'storage_path': storagePath,
      'url': url,
      'signed_url_expires_at': signedUrlExpiresAt?.toIso8601String(),
      'sort_order': sortOrder,
    };
  }

  factory StopPhoto.fromCacheJson(Map<String, dynamic> json) {
    final rawExpiresAt = json['signed_url_expires_at'] as String?;

    return StopPhoto(
      id: json['id'] as String?,
      storagePath: json['storage_path'] as String? ?? '',
      url: json['url'] as String? ?? '',
      signedUrlExpiresAt:
          rawExpiresAt == null ? null : DateTime.tryParse(rawExpiresAt),
      sortOrder: json['sort_order'] as int? ?? 0,
    );
  }
}

class ParkingSpot {
  const ParkingSpot({
    this.id,
    required this.name,
    required this.mapUrl,
    this.sortOrder = 0,
  });

  final String? id;

  final String name;
  final String mapUrl;
  final int sortOrder;

  ParkingSpot copyWith({
    String? id,
    String? name,
    String? mapUrl,
    int? sortOrder,
  }) {
    return ParkingSpot(
      id: id ?? this.id,
      name: name ?? this.name,
      mapUrl: mapUrl ?? this.mapUrl,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'name': name,
      'map_url': mapUrl,
      'sort_order': sortOrder,
    };
  }

  factory ParkingSpot.fromJson(Map<String, dynamic> json) {
    return ParkingSpot(
      id: json['id'] as String?,
      name: json['name'] as String? ?? '',
      mapUrl: json['map_url'] as String? ?? '',
      sortOrder: json['sort_order'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toCacheJson() => toJson();
}

/// A fixed appointment on the stop's date, expressed in trip-local time.
class StopReservation {
  const StopReservation({
    required this.localTime,
    this.meeting,
    this.address,
    this.url,
  });

  final String localTime;
  final String? meeting;
  final String? address;
  final String? url;

  static final _clock = RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$');

  static bool isLocalTime(String value) => _clock.hasMatch(value);

  static StopReservation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final time = raw['local_time'];
    if (time is! String || !isLocalTime(time)) return null;
    return StopReservation(
      localTime: time,
      meeting: _optionalText(raw['meeting']),
      address: _optionalText(raw['address']),
      url: _optionalText(raw['url']),
    );
  }

  static String? _optionalText(Object? raw) =>
      raw is String && raw.trim().isNotEmpty ? raw.trim() : null;

  static Uri? webUri(String? url) {
    final raw = url?.trim() ?? '';
    if (RegExp(r'[\s\\]').hasMatch(raw)) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.authority.contains('@')) {
      return null;
    }
    return uri;
  }

  Map<String, dynamic> toJson() => {
        'local_time': localTime,
        if (meeting != null) 'meeting': meeting,
        if (address != null) 'address': address,
        if (url != null) 'url': url,
      };
}

class StopItem {
  const StopItem({
    this.id,
    required this.title,
    this.timeLabel,
    this.note,
    this.badge,
    this.mapUrl,
    this.color,
    this.isHighlight = false,
    this.reservation,
    this.parkingSpots = const [],
    this.photos = const [],
    this.sortOrder = 0,
    this.transition,
  });

  final String? id;

  final String title;
  final String? timeLabel;
  final String? note;
  final String? badge;
  final String? mapUrl;
  final String? color;
  final bool isHighlight;
  final StopReservation? reservation;
  final List<ParkingSpot> parkingSpots;
  final List<StopPhoto> photos;
  final int sortOrder;
  final StopTransition? transition;

  StopItem copyWith({
    String? id,
    String? title,
    String? timeLabel,
    String? note,
    String? badge,
    String? mapUrl,
    String? color,
    bool? isHighlight,
    List<ParkingSpot>? parkingSpots,
    List<StopPhoto>? photos,
    int? sortOrder,
  }) {
    return StopItem(
      id: id ?? this.id,
      title: title ?? this.title,
      timeLabel: timeLabel ?? this.timeLabel,
      note: note ?? this.note,
      badge: badge ?? this.badge,
      mapUrl: mapUrl ?? this.mapUrl,
      color: color ?? this.color,
      isHighlight: isHighlight ?? this.isHighlight,
      reservation: reservation,
      parkingSpots: parkingSpots ?? this.parkingSpots,
      photos: photos ?? this.photos,
      sortOrder: sortOrder ?? this.sortOrder,
      transition: transition,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      'title': title,
      'time': _normalizeTimeValue(timeLabel),
      'note': note,
      'badge': badge,
      'map_url': mapUrl,
      'color': color,
      'is_highlight': isHighlight,
      'reservation': reservation?.toJson(),
      'sort_order': sortOrder,
      'transition': transition?.toJson(),
    };
  }

  factory StopItem.fromJson(
    Map<String, dynamic> json, {
    List<ParkingSpot> parkingSpots = const [],
    List<StopPhoto> photos = const [],
  }) {
    return StopItem(
      id: json['id'] as String?,
      title: json['title'] as String? ?? '',
      timeLabel: _normalizeTimeValue(json['time'] as String?),
      note: json['note'] as String?,
      badge: json['badge'] as String?,
      mapUrl: json['map_url'] as String?,
      color: json['color'] as String?,
      isHighlight: json['is_highlight'] as bool? ?? false,
      reservation: StopReservation.fromJson(json['reservation']),
      parkingSpots: parkingSpots,
      photos: photos,
      sortOrder: json['sort_order'] as int? ?? 0,
      transition: StopTransition.fromJson(json['transition']),
    );
  }

  Map<String, dynamic> toCacheJson() {
    return {
      ...toJson(),
      'parking_spots': [
        for (final parkingSpot in parkingSpots) parkingSpot.toCacheJson(),
      ],
      'photos': [
        for (final photo in photos) photo.toCacheJson(),
      ],
    };
  }

  factory StopItem.fromCacheJson(Map<String, dynamic> json) {
    return StopItem.fromJson(
      json,
      parkingSpots: [
        for (final parkingSpotJson in _jsonMapList(json['parking_spots']))
          ParkingSpot.fromJson(parkingSpotJson),
      ],
      photos: [
        for (final photoJson in _jsonMapList(json['photos']))
          StopPhoto.fromCacheJson(photoJson),
      ],
    );
  }
}

class TripDay {
  const TripDay({
    required this.id,
    required this.label,
    required this.dateLabel,
    required this.subtitle,
    required this.stops,
    this.date,
  });

  final String id;
  final String label;
  final String dateLabel;
  final String subtitle;
  final List<StopItem> stops;

  /// Calendar date of this itinerary day; absent in legacy snapshots.
  final DateTime? date;

  TripDay copyWith({
    String? id,
    String? label,
    String? dateLabel,
    String? subtitle,
    List<StopItem>? stops,
    DateTime? date,
  }) {
    return TripDay(
      id: id ?? this.id,
      label: label ?? this.label,
      dateLabel: dateLabel ?? this.dateLabel,
      subtitle: subtitle ?? this.subtitle,
      stops: stops ?? this.stops,
      date: date ?? this.date,
    );
  }

  Map<String, dynamic> toCacheJson() {
    return {
      'id': id,
      'label': label,
      'date_label': dateLabel,
      'date': date?.toIso8601String(),
      'subtitle': subtitle,
      'stops': [
        for (final stop in stops) stop.toCacheJson(),
      ],
    };
  }

  factory TripDay.fromCacheJson(Map<String, dynamic> json) {
    return TripDay(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      dateLabel: json['date_label'] as String? ?? '',
      date: DateTime.tryParse(json['date'] as String? ?? ''),
      subtitle: json['subtitle'] as String? ?? '',
      stops: [
        for (final stopJson in _jsonMapList(json['stops']))
          StopItem.fromCacheJson(stopJson),
      ],
    );
  }
}

class TripSummary {
  const TripSummary({
    required this.id,
    required this.title,
    required this.dateRange,
    required this.role,
    required this.days,
    this.shareCode,
    this.startDate,
    this.endDate,
    this.sharedFromTripId,
    this.color,
    this.customStopColors = const [],
    this.customColorNames = const {},
    this.permission,
    this.isArchived = false,
  });

  final String id;
  final String title;
  final String dateRange;
  final DateTime? startDate;
  final DateTime? endDate;

  DateTime? get resolvedStartDate =>
      startDate ?? (days.isEmpty ? null : days.first.date);
  DateTime? get resolvedEndDate =>
      endDate ?? (days.isEmpty ? null : days.last.date);
  final TripRole role;
  final List<TripDay> days;
  final String? shareCode;
  final String? sharedFromTripId;
  final String? color;
  final List<String> customStopColors;
  final Map<String, String> customColorNames;

  /// Permission for guests. `null` when [role] is [TripRole.owner].
  final TripPermission? permission;
  final bool isArchived;

  /// Whether the current user may edit this trip's content.
  bool get canEdit =>
      !isArchived &&
      (role == TripRole.owner || permission == TripPermission.editor);

  /// Whether the current user should be blocked from editing this trip.
  bool get isReadOnly => isArchived || !canEdit;

  TripSummary copyWith({
    String? id,
    String? title,
    String? dateRange,
    DateTime? startDate,
    DateTime? endDate,
    TripRole? role,
    List<TripDay>? days,
    String? shareCode,
    String? sharedFromTripId,
    String? color,
    List<String>? customStopColors,
    Map<String, String>? customColorNames,
    TripPermission? permission,
    bool? isArchived,
  }) {
    return TripSummary(
      id: id ?? this.id,
      title: title ?? this.title,
      dateRange: dateRange ?? this.dateRange,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      role: role ?? this.role,
      days: days ?? this.days,
      shareCode: shareCode ?? this.shareCode,
      sharedFromTripId: sharedFromTripId ?? this.sharedFromTripId,
      color: color ?? this.color,
      customStopColors: customStopColors ?? this.customStopColors,
      customColorNames: customColorNames ?? this.customColorNames,
      permission: permission ?? this.permission,
      isArchived: isArchived ?? this.isArchived,
    );
  }

  int get stopCount => days.fold(0, (sum, day) => sum + day.stops.length);

  Map<String, dynamic> toCacheJson() {
    return {
      'id': id,
      'title': title,
      'date_range': dateRange,
      'start_date': resolvedStartDate?.toIso8601String(),
      'end_date': resolvedEndDate?.toIso8601String(),
      'role': role.name,
      'days': [
        for (final day in days) day.toCacheJson(),
      ],
      'share_code': shareCode,
      'shared_from_trip_id': sharedFromTripId,
      'color': color,
      'custom_stop_colors': customStopColors,
      'custom_color_names': customColorNames,
      'permission': permission?.name,
      'is_archived': isArchived,
    };
  }

  factory TripSummary.fromCacheJson(Map<String, dynamic> json) {
    final role = _tripRoleFromCache(json['role'] as String?);
    if (role == null) {
      throw const FormatException('Invalid cached trip role.');
    }

    return TripSummary(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      dateRange: json['date_range'] as String? ?? '',
      startDate: DateTime.tryParse(json['start_date'] as String? ?? ''),
      endDate: DateTime.tryParse(json['end_date'] as String? ?? ''),
      role: role,
      days: [
        for (final dayJson in _jsonMapList(json['days']))
          TripDay.fromCacheJson(dayJson),
      ],
      shareCode: json['share_code'] as String?,
      sharedFromTripId: json['shared_from_trip_id'] as String?,
      color: json['color'] as String?,
      customStopColors: _stringList(json['custom_stop_colors']),
      customColorNames: parseCustomColorNames(json['custom_color_names']),
      permission: _tripPermissionFromCache(json['permission'] as String?),
      isArchived: json['is_archived'] as bool? ?? false,
    );
  }
}

List<StopItem> sortStopsChronologically(Iterable<StopItem> stops) {
  final indexedStops = [
    for (var index = 0; index < stops.length; index += 1)
      _IndexedStop(stop: stops.elementAt(index), index: index),
  ];

  indexedStops.sort((left, right) {
    final leftMinutes = parseTimeLabelToMinutes(left.stop.timeLabel);
    final rightMinutes = parseTimeLabelToMinutes(right.stop.timeLabel);

    if (leftMinutes == null && rightMinutes != null) {
      return 1;
    }
    if (leftMinutes != null && rightMinutes == null) {
      return -1;
    }
    if (leftMinutes != null && rightMinutes != null) {
      final timeComparison = leftMinutes.compareTo(rightMinutes);
      if (timeComparison != 0) {
        return timeComparison;
      }
    }

    final sortComparison = left.stop.sortOrder.compareTo(right.stop.sortOrder);
    if (sortComparison != 0) {
      return sortComparison;
    }

    return left.index.compareTo(right.index);
  });

  return [for (final item in indexedStops) item.stop];
}

int? parseTimeLabelToMinutes(String? rawValue) {
  final normalizedValue = _normalizeTimeValue(rawValue);
  if (normalizedValue == null) {
    return null;
  }

  final parts = normalizedValue.split(':');
  if (parts.length != 2) {
    return null;
  }

  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) {
    return null;
  }

  return hour * 60 + minute;
}

String? _normalizeTimeValue(String? rawValue) {
  if (rawValue == null || rawValue.isEmpty) {
    return null;
  }

  final parts = rawValue.split(':');
  if (parts.length < 2) {
    return rawValue;
  }

  final hour = parts[0].padLeft(2, '0');
  final minute = parts[1].padLeft(2, '0');
  return '$hour:$minute';
}

class _IndexedStop {
  const _IndexedStop({required this.stop, required this.index});

  final StopItem stop;
  final int index;
}

List<Map<String, dynamic>> _jsonMapList(Object? value) {
  if (value is! List) {
    return const [];
  }

  return [
    for (final item in value)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return List<String>.unmodifiable(
    value.whereType<String>().toList(growable: false),
  );
}

TripRole? _tripRoleFromCache(String? value) {
  switch (value) {
    case 'guest':
      return TripRole.guest;
    case 'owner':
      return TripRole.owner;
    default:
      return null;
  }
}

TripPermission? _tripPermissionFromCache(String? value) {
  switch (value) {
    case 'editor':
      return TripPermission.editor;
    case 'viewer':
      return TripPermission.viewer;
    default:
      return null;
  }
}

/// Missing name metadata in older snapshots is valid.
Map<String, String> parseCustomColorNames(Object? value) => value is Map
    ? {
        for (final entry in value.entries)
          if (entry.key is String && entry.value is String)
            (entry.key as String).toUpperCase(): entry.value as String
      }
    : const {};
