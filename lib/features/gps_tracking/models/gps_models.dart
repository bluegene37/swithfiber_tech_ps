// Live GPS tracking models matching SwitchReadApi /api/v2/gps/* contracts.

/// Validated technician activity states accepted by `POST /api/v2/gps/pings/batch`.
class GpsActivityState {
  GpsActivityState._();

  static const String moving = 'MOVING';
  static const String idle = 'IDLE';
  static const String onSite = 'ON_SITE';
  static const String offDuty = 'OFF_DUTY';

  static String normalize(String? raw, {required bool isMoving}) {
    final upper = raw?.trim().toUpperCase() ?? '';
    return switch (upper) {
      moving || idle || onSite || offDuty => upper,
      _ => isMoving ? moving : idle,
    };
  }
}

/// High-level state of the foreground GPS tracking pipeline for Settings/UI.
/*
enum GpsTrackingStatus {
  disabledByPolicy('Disabled by Admin'),
  permissionDenied('Permission Needed'),
  pausedOffDuty('Paused (Off Duty)'),
  waitingForFix('Waiting for GPS Fix'),
  trackingActive('Active'),
  trackingOnSite('Active · On Site'),
  error('Sync Attention');

  const GpsTrackingStatus(this.label);

  final String label;
}
*/
// Gene - Dec, 19, 2026: split disclosure needed and device GPS off from permission denied
enum GpsTrackingStatus {
  disabledByPolicy('Disabled by Admin'),
  disclosureRequired('Setup Needed'),
  locationDisabled('Location Off'),
  permissionDenied('Permission Needed'),
  pausedOffDuty('Paused (Off Duty)'),
  waitingForFix('Waiting for GPS Fix'),
  trackingActive('Active'),
  trackingOnSite('Active · On Site'),
  error('Sync Attention');

  const GpsTrackingStatus(this.label);

  final String label;
}

/// Server-governed mobile GPS tracking policy from `GET /api/v2/gps/config`.
class GpsTrackingConfig {
  final bool schemaReady;
  final bool trackingEnabled;
  final bool shiftOnly;
  final int movingIntervalSeconds;
  final int minDistanceMeters;
  final int stationaryHeartbeatSeconds;
  final int maxAccuracyMeters;
  final int rawRetentionDays;
  final int liveStaleMinutes;
  final int maxBatchSize;
  final String? updatedBy;
  final DateTime? updatedAtUtc;

  const GpsTrackingConfig({
    this.schemaReady = true,
    this.trackingEnabled = true,
    this.shiftOnly = true,
    this.movingIntervalSeconds = 20,
    this.minDistanceMeters = 35,
    this.stationaryHeartbeatSeconds = 240,
    this.maxAccuracyMeters = 100,
    this.rawRetentionDays = 60,
    this.liveStaleMinutes = 5,
    this.maxBatchSize = 250,
    this.updatedBy,
    this.updatedAtUtc,
  });

  static const GpsTrackingConfig defaults = GpsTrackingConfig();

  factory GpsTrackingConfig.fromJson(Map<String, dynamic> json) {
    int readInt(String key, int fallback, int min, int max) {
      final raw = json[key];
      final parsed = raw is int
          ? raw
          : (raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}'));
      if (parsed == null) return fallback;
      return parsed.clamp(min, max);
    }

    bool readBool(String key, bool fallback) {
      final raw = json[key];
      if (raw is bool) return raw;
      if (raw is num) return raw != 0;
      if (raw is String) {
        final lower = raw.trim().toLowerCase();
        if (lower == 'true' || lower == '1') return true;
        if (lower == 'false' || lower == '0') return false;
      }
      return fallback;
    }

    final updatedAtRaw = json['updatedAtUtc']?.toString();
    final updatedAt = updatedAtRaw == null || updatedAtRaw.trim().isEmpty
        ? null
        : DateTime.tryParse(updatedAtRaw)?.toUtc();

    return GpsTrackingConfig(
      schemaReady: readBool('schemaReady', true),
      trackingEnabled: readBool('trackingEnabled', true),
      shiftOnly: readBool('shiftOnly', true),
      movingIntervalSeconds: readInt('movingIntervalSeconds', 20, 5, 300),
      minDistanceMeters: readInt('minDistanceMeters', 35, 5, 500),
      stationaryHeartbeatSeconds:
          readInt('stationaryHeartbeatSeconds', 240, 30, 3600),
      maxAccuracyMeters: readInt('maxAccuracyMeters', 100, 10, 5000),
      rawRetentionDays: readInt('rawRetentionDays', 60, 7, 365),
      liveStaleMinutes: readInt('liveStaleMinutes', 5, 1, 120),
      maxBatchSize: readInt('maxBatchSize', 250, 1, 250),
      updatedBy: json['updatedBy']?.toString(),
      updatedAtUtc: updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaReady': schemaReady,
        'trackingEnabled': trackingEnabled,
        'shiftOnly': shiftOnly,
        'movingIntervalSeconds': movingIntervalSeconds,
        'minDistanceMeters': minDistanceMeters,
        'stationaryHeartbeatSeconds': stationaryHeartbeatSeconds,
        'maxAccuracyMeters': maxAccuracyMeters,
        'rawRetentionDays': rawRetentionDays,
        'liveStaleMinutes': liveStaleMinutes,
        'maxBatchSize': maxBatchSize,
        if (updatedBy != null) 'updatedBy': updatedBy,
        if (updatedAtUtc != null)
          'updatedAtUtc': updatedAtUtc!.toUtc().toIso8601String(),
      };
}

/// A single technician GPS breadcrumb persisted in the standalone `gps_queue`
/// SQLite database and uploaded directly to `POST /api/v2/gps/pings/batch`.
class GpsPingRecord {
  final int? id;
  final String accountScope;
  final DateTime recordedAtUtc;
  final double latitude;
  final double longitude;
  final int? accuracyMeters;
  final double? speedKmh;
  final int? headingDeg;
  final int? batteryPct;
  final bool isMoving;
  final bool isMocked;
  final bool isCharging;
  final bool isOfflineBackfill;
  final String activityState;
  final int? teamId;
  final int? workClockSessionId;
  final String? entityType;
  final int? entityId;
  final DateTime createdAtUtc;

  GpsPingRecord({
    this.id,
    required this.accountScope,
    required DateTime recordedAtUtc,
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.speedKmh,
    this.headingDeg,
    this.batteryPct,
    required this.isMoving,
    this.isMocked = false,
    this.isCharging = false,
    this.isOfflineBackfill = false,
    String? activityState,
    this.teamId,
    this.workClockSessionId,
    this.entityType,
    this.entityId,
    DateTime? createdAtUtc,
  })  : recordedAtUtc = truncateToSecondUtc(recordedAtUtc),
        activityState =
            GpsActivityState.normalize(activityState, isMoving: isMoving),
        createdAtUtc = (createdAtUtc ?? DateTime.now().toUtc()).toUtc();

  /// Truncates a timestamp to whole UTC seconds to match SQL `DATETIME2(0)` and
  /// server-side `(UserId, RecordedAtUtc)` deduplication.
  static DateTime truncateToSecondUtc(DateTime dt) {
    final u = dt.toUtc();
    return DateTime.utc(u.year, u.month, u.day, u.hour, u.minute, u.second);
  }

  static double _roundTo6(double value) =>
      double.parse(value.toStringAsFixed(6));

  static double? _normalizeSpeed(double? raw) {
    if (raw == null || raw.isNaN || raw.isInfinite) return null;
    final clamped = raw.clamp(0.0, 350.0).toDouble();
    return double.parse(clamped.toStringAsFixed(1));
  }

  static int? _normalizeHeading(int? raw) {
    if (raw == null) return null;
    var h = raw % 360;
    if (h < 0) h += 360;
    return h;
  }

  static int? _normalizeBattery(int? raw) {
    if (raw == null) return null;
    return raw.clamp(0, 100);
  }

  static String? _normalizeEntityType(String? raw) {
    final upper = raw?.trim().toUpperCase() ?? '';
    return switch (upper) {
      'JOB_ORDER' || 'JO' => 'JOB_ORDER',
      'SERVICE_ORDER' || 'SO' => 'SERVICE_ORDER',
      _ => null,
    };
  }

  /// Serializes this ping into the exact camelCase `GpsPingInput` JSON shape
  /// expected by SwitchReadApi `POST /api/v2/gps/pings/batch`.
  Map<String, dynamic> toApiJson({DateTime? nowUtc}) {
    final refNow = (nowUtc ?? DateTime.now().toUtc()).toUtc();
    final backfill = isOfflineBackfill ||
        refNow.difference(recordedAtUtc) >= const Duration(minutes: 3);
    final normalizedSpeed = _normalizeSpeed(speedKmh);
    final normalizedHeading = _normalizeHeading(headingDeg);
    final normalizedBattery = _normalizeBattery(batteryPct);
    final normalizedEntityType = _normalizeEntityType(entityType);

    return <String, dynamic>{
      'recordedAtUtc': recordedAtUtc.toUtc().toIso8601String(),
      'latitude': _roundTo6(latitude),
      'longitude': _roundTo6(longitude),
      if (accuracyMeters != null) 'accuracyMeters': accuracyMeters!.clamp(0, 5000),
      if (normalizedSpeed != null) 'speedKmh': normalizedSpeed,
      if (normalizedHeading != null) 'headingDeg': normalizedHeading,
      if (normalizedBattery != null) 'batteryPct': normalizedBattery,
      'isMoving': isMoving,
      'isMocked': isMocked,
      'isCharging': isCharging,
      'isOfflineBackfill': backfill,
      'activityState':
          GpsActivityState.normalize(activityState, isMoving: isMoving),
      if (teamId != null && teamId! > 0) 'teamId': teamId,
      if (workClockSessionId != null && workClockSessionId! > 0)
        'workClockSessionId': workClockSessionId,
      if (normalizedEntityType != null) 'entityType': normalizedEntityType,
      if (entityId != null && entityId! > 0) 'entityId': entityId,
    };
  }

  Map<String, Object?> toRow() => <String, Object?>{
        'account_scope': accountScope,
        'recorded_at_utc': recordedAtUtc.toUtc().toIso8601String(),
        'latitude': _roundTo6(latitude),
        'longitude': _roundTo6(longitude),
        'accuracy_meters': accuracyMeters,
        'speed_kmh': _normalizeSpeed(speedKmh),
        'heading_deg': _normalizeHeading(headingDeg),
        'battery_pct': _normalizeBattery(batteryPct),
        'is_moving': isMoving ? 1 : 0,
        'is_mocked': isMocked ? 1 : 0,
        'is_charging': isCharging ? 1 : 0,
        'is_offline_backfill': isOfflineBackfill ? 1 : 0,
        'activity_state':
            GpsActivityState.normalize(activityState, isMoving: isMoving),
        'team_id': teamId,
        'work_clock_session_id': workClockSessionId,
        'entity_type': _normalizeEntityType(entityType),
        'entity_id': entityId,
        'created_at_utc': createdAtUtc.toUtc().toIso8601String(),
      };

  factory GpsPingRecord.fromRow(Map<String, Object?> row) {
    int? asInt(Object? v) =>
        v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'));
    double? asDouble(Object? v) =>
        v is double ? v : (v is num ? v.toDouble() : double.tryParse('${v ?? ''}'));
    bool asBool(Object? v) =>
        v is bool ? v : (v is num ? v != 0 : '${v ?? ''}' == '1');

    return GpsPingRecord(
      id: asInt(row['id']),
      accountScope: (row['account_scope'] ?? '').toString(),
      recordedAtUtc:
          DateTime.tryParse('${row['recorded_at_utc'] ?? ''}')?.toUtc() ??
              DateTime.now().toUtc(),
      latitude: asDouble(row['latitude']) ?? 0.0,
      longitude: asDouble(row['longitude']) ?? 0.0,
      accuracyMeters: asInt(row['accuracy_meters']),
      speedKmh: asDouble(row['speed_kmh']),
      headingDeg: asInt(row['heading_deg']),
      batteryPct: asInt(row['battery_pct']),
      isMoving: asBool(row['is_moving']),
      isMocked: asBool(row['is_mocked']),
      isCharging: asBool(row['is_charging']),
      isOfflineBackfill: asBool(row['is_offline_backfill']),
      activityState: row['activity_state']?.toString(),
      teamId: asInt(row['team_id']),
      workClockSessionId: asInt(row['work_clock_session_id']),
      entityType: row['entity_type']?.toString(),
      entityId: asInt(row['entity_id']),
      createdAtUtc:
          DateTime.tryParse('${row['created_at_utc'] ?? ''}')?.toUtc() ??
              DateTime.now().toUtc(),
    );
  }
}

/// Response payload from `POST /api/v2/gps/pings/batch`.
class GpsBatchIngestResult {
  final int accepted;
  final int skippedDuplicates;
  final int rejected;
  final bool liveUpdated;
  final DateTime? serverTimeUtc;
  final int recommendedIntervalSeconds;
  final List<String> rejectionReasons;

  const GpsBatchIngestResult({
    required this.accepted,
    required this.skippedDuplicates,
    required this.rejected,
    required this.liveUpdated,
    this.serverTimeUtc,
    this.recommendedIntervalSeconds = 20,
    this.rejectionReasons = const <String>[],
  });

  bool get rejectedAllForDisabledPolicy =>
      accepted == 0 &&
      rejected > 0 &&
      !liveUpdated &&
      rejectionReasons.any(
        (r) => r.toLowerCase().contains('disabled by administrator'),
      );

  factory GpsBatchIngestResult.fromJson(Map<String, dynamic> json) {
    int readInt(String key, int fallback) {
      final raw = json[key];
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      return int.tryParse('${raw ?? ''}') ?? fallback;
    }

    final reasonsRaw = json['rejectionReasons'];
    final reasons = reasonsRaw is List
        ? reasonsRaw.map((e) => e.toString()).toList(growable: false)
        : const <String>[];

    final serverTimeRaw = json['serverTimeUtc']?.toString();
    return GpsBatchIngestResult(
      accepted: readInt('accepted', 0),
      skippedDuplicates: readInt('skippedDuplicates', 0),
      rejected: readInt('rejected', 0),
      liveUpdated: json['liveUpdated'] == true,
      serverTimeUtc: serverTimeRaw == null || serverTimeRaw.trim().isEmpty
          ? null
          : DateTime.tryParse(serverTimeRaw)?.toUtc(),
      recommendedIntervalSeconds: readInt('recommendedIntervalSeconds', 20),
      rejectionReasons: reasons,
    );
  }
}
