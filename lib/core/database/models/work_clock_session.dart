// Gene - Dec, 13, 2026: PowerSync v15 work_clock_sessions model, summaries, and UTC duration formatters.
import '../sql_values.dart';

class WorkClockEntityType {
  static const String jobOrder = 'JOB_ORDER';
  static const String serviceOrder = 'SERVICE_ORDER';

  static String normalize(String raw) {
    final upper = raw.trim().toUpperCase();
    if (upper == serviceOrder ||
        upper == 'SERVICE' ||
        upper == 'SO' ||
        upper == 'SERVICE_ORDERS') {
      return serviceOrder;
    }
    return jobOrder;
  }
}

class WorkClockStatus {
  static const String running = 'RUNNING';
  static const String completed = 'COMPLETED';
  static const String cancelled = 'CANCELLED';

  static String normalize(String? raw) {
    final upper = (raw ?? '').trim().toUpperCase();
    return switch (upper) {
      running => running,
      completed => completed,
      cancelled => cancelled,
      _ => completed,
    };
  }
}

class WorkClockPauseReasons {
  static const String completed = 'Completed';
  static const String waitingForCustomer = 'Waiting for Customer';
  static const String breakTime = 'Break';
  static const String waitingForParts = 'Waiting for Parts';
  static const String rescheduled = 'Rescheduled';
  // Gene - Dec, 14, 2026: add Failed pause reason when closing work clock on failed orders
  static const String failed = 'Failed';
  static const String other = 'Other';

  /*
  static const List<String> all = [
    completed,
    waitingForCustomer,
    breakTime,
    waitingForParts,
    rescheduled,
    other,
  ];
  */
  // Gene - Dec, 14, 2026: include Failed in WorkClockPauseReasons.all
  static const List<String> all = [
    completed,
    waitingForCustomer,
    breakTime,
    waitingForParts,
    rescheduled,
    failed,
    other,
  ];
}

const String workClockSourceMobile = 'MOBILE_TECH_APP';

class WorkClockAlreadyRunningException implements Exception {
  final String existingSessionUid;
  final String message;

  const WorkClockAlreadyRunningException(
    this.existingSessionUid, {
    this.message = 'A clock is already running on this order.',
  });

  @override
  String toString() => message;
}

/// Parses an ISO-8601 UTC timestamp string or [DateTime] into UTC.
DateTime? parseUtcTimestamp(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw.toUtc();
  final s = raw.toString().trim();
  if (s.isEmpty || s == 'null') return null;
  final hasZone = s.endsWith('Z') ||
      s.endsWith('z') ||
      RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(s);
  final normalized = hasZone ? s : '${s}Z';
  final parsed = DateTime.tryParse(normalized) ?? DateTime.tryParse(s);
  return parsed?.toUtc();
}

/// Formats total seconds as zero-padded `HH:mm:ss`.
String formatClockHms(int totalSeconds) {
  final safe = totalSeconds < 0 ? 0 : totalSeconds;
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final seconds = safe % 60;
  return '${hours.toString().padLeft(2, '0')}:'
      '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}

/// Formats total seconds as compact human text (`1h 12m`, `4m 15s`, `32s`).
String formatClockReadable(int totalSeconds) {
  final safe = totalSeconds < 0 ? 0 : totalSeconds;
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final seconds = safe % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  if (minutes > 0) {
    return seconds > 0 ? '${minutes}m ${seconds}s' : '${minutes}m';
  }
  return '${seconds}s';
}

String? clipWorkClockText(String? value, int maxLength) {
  final clean = value?.trim();
  if (clean == null || clean.isEmpty) return null;
  if (clean.length <= maxLength) return clean;
  return clean.substring(0, maxLength);
}

class WorkClockSession {
  final String id; // SessionUid (UUID v4)
  final int? serverId; // Numeric DB Id once synced (null while offline-only)
  final String entityType; // JOB_ORDER | SERVICE_ORDER
  final int entityId;
  final int userId;
  final String status; // RUNNING | COMPLETED | CANCELLED
  final DateTime startedAtUtc;
  final DateTime? stoppedAtUtc;
  final int? durationSeconds;
  final String? startNotes;
  final String? stopNotes;
  final String? pauseReason;
  final String source;
  final DateTime createdAtUtc;
  final DateTime modifiedAtUtc;

  // Optional JOIN / REST display metadata (never stored in work_clock_sessions)
  final String? userFullName;
  final String? userUsername;
  final String? userEmail;
  final String? orderReference;
  final String? customerName;

  const WorkClockSession({
    required this.id,
    this.serverId,
    required this.entityType,
    required this.entityId,
    required this.userId,
    required this.status,
    required this.startedAtUtc,
    this.stoppedAtUtc,
    this.durationSeconds,
    this.startNotes,
    this.stopNotes,
    this.pauseReason,
    this.source = workClockSourceMobile,
    required this.createdAtUtc,
    required this.modifiedAtUtc,
    this.userFullName,
    this.userUsername,
    this.userEmail,
    this.orderReference,
    this.customerName,
  });

  bool get isRunning => status.toUpperCase() == WorkClockStatus.running;
  bool get isCompleted => status.toUpperCase() == WorkClockStatus.completed;
  bool get isCancelled => status.toUpperCase() == WorkClockStatus.cancelled;
  bool get isSynced => serverId != null && serverId! > 0;
  bool get isJobOrder => entityType.toUpperCase() == WorkClockEntityType.jobOrder;
  bool get isServiceOrder =>
      entityType.toUpperCase() == WorkClockEntityType.serviceOrder;

  String get displayOrderReference {
    final ref = orderReference?.trim();
    if (ref != null && ref.isNotEmpty) return ref;
    return isServiceOrder
        ? 'SO-${entityId.toString().padLeft(4, '0')}'
        : 'JO-$entityId';
  }

  String get displayTechnicianName {
    final full = userFullName?.trim();
    if (full != null && full.isNotEmpty) return full;
    final uname = userUsername?.trim();
    if (uname != null && uname.isNotEmpty) return uname;
    final mail = userEmail?.trim();
    if (mail != null && mail.isNotEmpty) return mail;
    return userId > 0 ? 'Tech #$userId' : 'Technician';
  }

  int elapsedSecondsAt(DateTime nowUtc) {
    if (isCancelled) return 0;
    if (isRunning) {
      final diff = nowUtc.toUtc().difference(startedAtUtc).inSeconds;
      return diff < 0 ? 0 : diff;
    }
    if (durationSeconds != null) {
      return durationSeconds! < 0 ? 0 : durationSeconds!;
    }
    if (stoppedAtUtc != null) {
      final diff = stoppedAtUtc!.difference(startedAtUtc).inSeconds;
      return diff < 0 ? 0 : diff;
    }
    return 0;
  }

  WorkClockSession copyWith({
    String? id,
    int? serverId,
    String? entityType,
    int? entityId,
    int? userId,
    String? status,
    DateTime? startedAtUtc,
    DateTime? stoppedAtUtc,
    bool clearStoppedAt = false,
    int? durationSeconds,
    bool clearDurationSeconds = false,
    String? startNotes,
    String? stopNotes,
    String? pauseReason,
    String? source,
    DateTime? createdAtUtc,
    DateTime? modifiedAtUtc,
    String? userFullName,
    String? userUsername,
    String? userEmail,
    String? orderReference,
    String? customerName,
  }) {
    return WorkClockSession(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      userId: userId ?? this.userId,
      status: status ?? this.status,
      startedAtUtc: startedAtUtc ?? this.startedAtUtc,
      stoppedAtUtc: clearStoppedAt ? null : (stoppedAtUtc ?? this.stoppedAtUtc),
      durationSeconds: clearDurationSeconds
          ? null
          : (durationSeconds ?? this.durationSeconds),
      startNotes: startNotes ?? this.startNotes,
      stopNotes: stopNotes ?? this.stopNotes,
      pauseReason: pauseReason ?? this.pauseReason,
      source: source ?? this.source,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
      modifiedAtUtc: modifiedAtUtc ?? this.modifiedAtUtc,
      userFullName: userFullName ?? this.userFullName,
      userUsername: userUsername ?? this.userUsername,
      userEmail: userEmail ?? this.userEmail,
      orderReference: orderReference ?? this.orderReference,
      customerName: customerName ?? this.customerName,
    );
  }

  factory WorkClockSession.fromRow(Map<String, Object?> row) {
    final started =
        parseUtcTimestamp(row['started_at_utc']) ?? DateTime.now().toUtc();
    return WorkClockSession(
      id: rowText(row['id']) ?? '',
      serverId: rowIntOrNull(row['server_id']),
      entityType:
          WorkClockEntityType.normalize(rowText(row['entity_type']) ?? ''),
      entityId: rowInt(row['entity_id']),
      userId: rowInt(row['user_id']),
      status: WorkClockStatus.normalize(rowText(row['status'])),
      startedAtUtc: started,
      stoppedAtUtc: parseUtcTimestamp(row['stopped_at_utc']),
      durationSeconds: rowIntOrNull(row['duration_seconds']),
      startNotes: rowText(row['start_notes']),
      stopNotes: rowText(row['stop_notes']),
      pauseReason: rowText(row['pause_reason']),
      source: rowText(row['source'])?.trim().isNotEmpty == true
          ? rowText(row['source'])!.trim()
          : workClockSourceMobile,
      createdAtUtc: parseUtcTimestamp(row['created_at_utc']) ?? started,
      modifiedAtUtc: parseUtcTimestamp(row['modified_at_utc']) ?? started,
      userFullName: rowText(row['user_full_name']),
      userUsername: rowText(row['user_username']),
      userEmail: rowText(row['user_email']),
      orderReference: rowText(row['order_reference']),
      customerName: rowText(row['customer_name']),
    );
  }

  factory WorkClockSession.fromApiJson(Map<String, dynamic> json) {
    final rawSessionUid =
        (json['sessionUid'] ?? json['session_uid'] ?? '').toString().trim();
    final rawServerId = json['serverId'] ?? json['server_id'] ?? json['id'];
    final parsedServerId = rowIntOrNull(rawServerId);
    final effectiveId = rawSessionUid.isNotEmpty
        ? rawSessionUid
        : (json['id']?.toString().trim() ?? '');
    final started = parseUtcTimestamp(
          json['startedAtUtc'] ?? json['started_at_utc'],
        ) ??
        DateTime.now().toUtc();
    return WorkClockSession(
      id: effectiveId,
      serverId: (parsedServerId != null && parsedServerId > 0)
          ? parsedServerId
          : null,
      entityType: WorkClockEntityType.normalize(
        (json['entityType'] ?? json['entity_type'] ?? '').toString(),
      ),
      entityId: rowInt(json['entityId'] ?? json['entity_id']),
      userId: rowInt(json['userId'] ?? json['user_id']),
      status: WorkClockStatus.normalize(json['status']?.toString()),
      startedAtUtc: started,
      stoppedAtUtc: parseUtcTimestamp(
        json['stoppedAtUtc'] ?? json['stopped_at_utc'],
      ),
      durationSeconds: rowIntOrNull(
        json['durationSeconds'] ?? json['duration_seconds'],
      ),
      startNotes: rowText(json['startNotes'] ?? json['start_notes']),
      stopNotes: rowText(json['stopNotes'] ?? json['stop_notes']),
      pauseReason: rowText(json['pauseReason'] ?? json['pause_reason']),
      source: (json['source'] ?? workClockSourceMobile).toString().trim(),
      createdAtUtc: parseUtcTimestamp(
            json['createdAtUtc'] ?? json['created_at_utc'],
          ) ??
          started,
      modifiedAtUtc: parseUtcTimestamp(
            json['modifiedAtUtc'] ?? json['modified_at_utc'],
          ) ??
          started,
      userFullName: rowText(
        json['userFullName'] ??
            json['user_full_name'] ??
            json['technicianName'] ??
            json['technician_name'] ??
            json['fullName'],
      ),
      userUsername: rowText(
        json['userUsername'] ?? json['user_username'] ?? json['username'],
      ),
      userEmail: rowText(
        json['userEmail'] ?? json['user_email'] ?? json['email'],
      ),
      orderReference: rowText(
        json['orderReference'] ??
            json['order_reference'] ??
            json['ticketNumber'] ??
            json['accountNumber'],
      ),
      customerName: rowText(
        json['customerName'] ?? json['customer_name'],
      ),
    );
  }

  Map<String, Object?> toSqlRow() => {
        'id': id,
        'server_id': serverId,
        'entity_type': entityType,
        'entity_id': entityId,
        'user_id': userId,
        'status': status,
        'started_at_utc': startedAtUtc.toUtc().toIso8601String(),
        'stopped_at_utc': stoppedAtUtc?.toUtc().toIso8601String(),
        'duration_seconds': durationSeconds,
        'start_notes': startNotes,
        'stop_notes': stopNotes,
        'pause_reason': pauseReason,
        'source': source,
        'created_at_utc': createdAtUtc.toUtc().toIso8601String(),
        'modified_at_utc': modifiedAtUtc.toUtc().toIso8601String(),
      };
}

class OrderClockSummary {
  final String entityType;
  final int entityId;
  final List<WorkClockSession> sessions;
  final List<WorkClockSession> activeSessions;
  final WorkClockSession? myActiveSession;
  final int totalCompletedSeconds;
  final int sessionCount;
  final int cancelledCount;
  final DateTime? firstStartedAtUtc;
  final DateTime? latestStoppedAtUtc;

  const OrderClockSummary({
    required this.entityType,
    required this.entityId,
    this.sessions = const [],
    this.activeSessions = const [],
    this.myActiveSession,
    this.totalCompletedSeconds = 0,
    this.sessionCount = 0,
    this.cancelledCount = 0,
    this.firstStartedAtUtc,
    this.latestStoppedAtUtc,
  });

  bool get hasActiveClock => activeSessions.isNotEmpty;
  bool get isEmpty => sessions.isEmpty;

  int totalElapsedSecondsAt(DateTime nowUtc) {
    var total = totalCompletedSeconds;
    for (final s in activeSessions) {
      total += s.elapsedSecondsAt(nowUtc);
    }
    return total;
  }

  List<WorkClockSession> sessionsForUser(
    int userId, {
    bool includeCancelled = false,
  }) {
    return [
      for (final s in sessions)
        if (s.userId == userId && (includeCancelled || !s.isCancelled)) s,
    ];
  }

  List<WorkClockSession> otherActiveSessions(int currentUserId) {
    return [
      for (final s in activeSessions)
        if (s.userId != currentUserId) s,
    ];
  }

  WorkClockSession? latestCompletedSessionForUser(int userId) {
    for (final s in sessions) {
      if (s.isCompleted && (userId <= 0 || s.userId == userId)) {
        return s;
      }
    }
    return null;
  }

  factory OrderClockSummary.fromSessions({
    required String entityType,
    required int entityId,
    required List<WorkClockSession> sessions,
    required int currentUserId,
  }) {
    final sorted = List<WorkClockSession>.from(sessions)
      ..sort((a, b) => b.startedAtUtc.compareTo(a.startedAtUtc));

    final active = <WorkClockSession>[];
    WorkClockSession? mine;
    var completedSecs = 0;
    var nonCancelledCount = 0;
    var cancelled = 0;
    DateTime? firstStart;
    DateTime? latestStop;

    for (final s in sorted) {
      if (s.isCancelled) {
        cancelled++;
        continue;
      }
      nonCancelledCount++;
      if (firstStart == null || s.startedAtUtc.isBefore(firstStart)) {
        firstStart = s.startedAtUtc;
      }
      if (s.stoppedAtUtc != null &&
          (latestStop == null || s.stoppedAtUtc!.isAfter(latestStop))) {
        latestStop = s.stoppedAtUtc;
      }
      if (s.isRunning) {
        active.add(s);
        if (s.userId == currentUserId && mine == null) {
          mine = s;
        }
      } else if (s.isCompleted) {
        completedSecs += s.elapsedSecondsAt(s.stoppedAtUtc ?? s.startedAtUtc);
      }
    }

    return OrderClockSummary(
      entityType: entityType,
      entityId: entityId,
      sessions: sorted,
      activeSessions: active,
      myActiveSession: mine,
      totalCompletedSeconds: completedSecs,
      sessionCount: nonCancelledCount,
      cancelledCount: cancelled,
      firstStartedAtUtc: firstStart,
      latestStoppedAtUtc: latestStop,
    );
  }

  factory OrderClockSummary.fromApiJson(
    Map<String, dynamic> json, {
    required String entityType,
    required int entityId,
    required int currentUserId,
  }) {
    final rawSessions = json['sessions'];
    final parsed = <WorkClockSession>[];
    if (rawSessions is List) {
      for (final item in rawSessions) {
        if (item is Map<String, dynamic>) {
          parsed.add(WorkClockSession.fromApiJson(item));
        } else if (item is Map) {
          parsed.add(WorkClockSession.fromApiJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    if (parsed.isNotEmpty) {
      return OrderClockSummary.fromSessions(
        entityType: entityType,
        entityId: entityId,
        sessions: parsed,
        currentUserId: currentUserId,
      );
    }

    final rawActive = json['activeSessions'];
    final activeList = <WorkClockSession>[
      if (rawActive is List)
        for (final item in rawActive)
          if (item is Map<String, dynamic>)
            WorkClockSession.fromApiJson(item)
          else if (item is Map)
            WorkClockSession.fromApiJson(Map<String, dynamic>.from(item)),
    ];
    final myRaw = json['myActiveSession'];
    final mySession = myRaw is Map<String, dynamic>
        ? WorkClockSession.fromApiJson(myRaw)
        : (myRaw is Map
            ? WorkClockSession.fromApiJson(Map<String, dynamic>.from(myRaw))
            : null);

    return OrderClockSummary(
      entityType: entityType,
      entityId: entityId,
      sessions: activeList,
      activeSessions: activeList,
      myActiveSession: mySession,
      totalCompletedSeconds: rowInt(json['totalCompletedSeconds']),
      sessionCount: rowInt(json['sessionCount']),
      firstStartedAtUtc: parseUtcTimestamp(json['firstStartedAtUtc']),
      latestStoppedAtUtc: parseUtcTimestamp(json['latestStoppedAtUtc']),
    );
  }
}

class WorkClockHistoryPage {
  final List<WorkClockSession> items;
  final int totalCount;
  final int pageNumber;
  final int pageSize;
  final int totalPages;
  final int totalDurationSeconds;

  const WorkClockHistoryPage({
    this.items = const [],
    this.totalCount = 0,
    this.pageNumber = 1,
    this.pageSize = 50,
    this.totalPages = 1,
    this.totalDurationSeconds = 0,
  });

  factory WorkClockHistoryPage.fromApiJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <WorkClockSession>[
      if (rawItems is List)
        for (final item in rawItems)
          if (item is Map<String, dynamic>)
            WorkClockSession.fromApiJson(item)
          else if (item is Map)
            WorkClockSession.fromApiJson(Map<String, dynamic>.from(item)),
    ];
    return WorkClockHistoryPage(
      items: items,
      totalCount: rowInt(json['totalCount'], items.length),
      pageNumber: rowInt(json['pageNumber'], 1),
      pageSize: rowInt(json['pageSize'], 50),
      totalPages: rowInt(json['totalPages'], 1),
      totalDurationSeconds: rowInt(json['totalDurationSeconds']),
    );
  }
}
