// Gene - Nov, 23, 2026: Added NAP port occupancy calculation and job/service-order to LCP/NAP pole matching helpers.
import '../../jobs/models/job_order_model.dart';
import '../../service_orders/models/service_order_model.dart';
import '../models/lcp_nap_model.dart';

/// Describes a subscriber or ticket currently occupying a port on a NAP box.
class OccupiedPortInfo {
  final int portNumber;
  final String portLabel;
  final String subscriberName;
  final String reference;
  final String status;
  final bool isServiceOrder;

  const OccupiedPortInfo({
    required this.portNumber,
    required this.portLabel,
    required this.subscriberName,
    required this.reference,
    required this.status,
    this.isServiceOrder = false,
  });
}

/// Extracts the positive integer port number from raw port strings like
/// `'PORT 004'`, `'Port 4'`, `'P4'`, or `'4'`. Returns `null` for `'0'` or blank.
int? parsePortNumber(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '0') return null;
  final match = RegExp(r'(\d+)').firstMatch(trimmed);
  if (match == null) return null;
  final value = int.tryParse(match.group(1)!);
  if (value == null || value <= 0) return null;
  return value;
}

String _compact(String raw) =>
    raw.trim().toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');

int? _extractNumber(String raw, String prefix) {
  final clean = raw.trim();
  if (clean.isEmpty || clean == '0') return null;
  final prefixed = RegExp(
    '^$prefix[-\\s_]*0*(\\d+)\$',
    caseSensitive: false,
  ).firstMatch(clean);
  if (prefixed != null) {
    final n = int.tryParse(prefixed.group(1)!);
    return (n != null && n > 0) ? n : null;
  }
  final bare = RegExp(r'^0*(\d+)$').firstMatch(clean);
  if (bare != null) {
    final n = int.tryParse(bare.group(1)!);
    return (n != null && n > 0) ? n : null;
  }
  return null;
}

bool _lcpMatches(LcpNapDto location, {int? lcpId, String? lcpName}) {
  final locLcp = location.lcp.trim();
  final hasLcpName =
      lcpName != null && lcpName.trim().isNotEmpty && lcpName.trim() != '0';
  final hasLcpId = lcpId != null && lcpId > 0;
  if (!hasLcpName && !hasLcpId) return true;
  if (locLcp.isEmpty) return false;

  if (hasLcpName) {
    if (_compact(locLcp) == _compact(lcpName)) return true;
    final locNum = _extractNumber(locLcp, 'lcp');
    final targetNum = _extractNumber(lcpName, 'lcp');
    if (locNum != null && targetNum != null) return locNum == targetNum;
    return false;
  }

  // Only lcpId is given
  final locNum = _extractNumber(locLcp, 'lcp');
  if (locNum != null) return locNum == lcpId;
  return false;
}

bool _napMatches(LcpNapDto location, {String? napName}) {
  if (napName == null) return false;
  final clean = napName.trim();
  if (clean.isEmpty || clean == '0') return false;

  final compactTarget = _compact(clean);
  if (_compact(location.lcpNap) == compactTarget) return true;
  if (_compact(location.nap) == compactTarget) return true;

  final locNum = _extractNumber(location.nap, 'nap');
  final targetNum = _extractNumber(clean, 'nap');
  if (locNum != null && targetNum != null && locNum == targetNum) {
    return true;
  }
  return false;
}

/// Returns true if [location] matches the supplied NAP/LCP identifiers.
bool matchesNapLocation(
  LcpNapDto location, {
  int? napId,
  String? napName,
  int? lcpId,
  String? lcpName,
}) {
  if (napId != null && napId > 0 && location.id == napId) {
    return true;
  }
  if (napName != null && napName.trim().isNotEmpty && napName.trim() != '0') {
    final compactTarget = _compact(napName);
    if (location.lcpNap.trim().isNotEmpty &&
        _compact(location.lcpNap) == compactTarget) {
      return true;
    }
    if (_napMatches(location, napName: napName) &&
        _lcpMatches(location, lcpId: lcpId, lcpName: lcpName)) {
      return true;
    }
  }
  if (napId != null && napId > 0) {
    final syntheticNap = 'NAP $napId';
    if (_napMatches(location, napName: syntheticNap) &&
        _lcpMatches(location, lcpId: lcpId, lcpName: lcpName)) {
      return true;
    }
  }
  return false;
}

/// Finds the matching [LcpNapDto] from [locations], or `null` when none matches.
LcpNapDto? findMatchingNapLocation(
  List<LcpNapDto> locations, {
  int? napId,
  String? napName,
  int? lcpId,
  String? lcpName,
}) {
  // Prefer direct ID match first when available.
  if (napId != null && napId > 0) {
    for (final loc in locations) {
      if (loc.id == napId) return loc;
    }
  }
  for (final loc in locations) {
    if (matchesNapLocation(
      loc,
      napId: napId,
      napName: napName,
      lcpId: lcpId,
      lcpName: lcpName,
    )) {
      return loc;
    }
  }
  return null;
}

class _IndexedOccupancyRecord {
  final int orderSequence;
  final OccupiedPortInfo info;
  final int? lcpId;
  final String? lcpName;

  const _IndexedOccupancyRecord({
    required this.orderSequence,
    required this.info,
    this.lcpId,
    this.lcpName,
  });
}

/// Precomputed O(1) lookup index for occupied ports across a collection of
/// [JobOrderDto]s, [ServiceOrderDto]s, and optional external lookup port sets.
class NapOccupiedPortsIndex {
  final Map<int, List<_IndexedOccupancyRecord>> _byLocationId;
  final Map<String, List<_IndexedOccupancyRecord>> _byLcpNapCompact;
  final Map<String, List<_IndexedOccupancyRecord>> _byNapCompact;
  final Map<int, List<_IndexedOccupancyRecord>> _byNapNum;
  final Map<String, Set<int>> _usedPortsLookup;

  const NapOccupiedPortsIndex._({
    required Map<int, List<_IndexedOccupancyRecord>> byLocationId,
    required Map<String, List<_IndexedOccupancyRecord>> byLcpNapCompact,
    required Map<String, List<_IndexedOccupancyRecord>> byNapCompact,
    required Map<int, List<_IndexedOccupancyRecord>> byNapNum,
    required Map<String, Set<int>> usedPortsLookup,
  })  : _byLocationId = byLocationId,
        _byLcpNapCompact = byLcpNapCompact,
        _byNapCompact = byNapCompact,
        _byNapNum = byNapNum,
        _usedPortsLookup = usedPortsLookup;

  /// Resolves occupied port entries (1..[location.portTotal]) for [location]
  /// in O(1) amortized time matching [computeNapPortOccupancy] semantics.
  Map<int, OccupiedPortInfo> occupiedFor(LcpNapDto location) {
    final occupied = <int, OccupiedPortInfo>{};
    final total = location.portTotal;
    if (total <= 0) return occupied;

    final matched = <_IndexedOccupancyRecord>[];
    final byId = _byLocationId[location.id];
    if (byId != null) {
      matched.addAll(byId);
    }

    final compactLocLcpNap = _compact(location.lcpNap);
    if (compactLocLcpNap.isNotEmpty) {
      final byCombo = _byLcpNapCompact[compactLocLcpNap];
      if (byCombo != null) {
        matched.addAll(byCombo);
      }
    }

    final compactLocNap = _compact(location.nap);
    final napNum = _extractNumber(location.nap, 'nap');
    final seenNapCandidates = <_IndexedOccupancyRecord>[];

    if (compactLocNap.isNotEmpty) {
      final list = _byNapCompact[compactLocNap];
      if (list != null) seenNapCandidates.addAll(list);
    }
    if (napNum != null) {
      final list = _byNapNum[napNum];
      if (list != null) seenNapCandidates.addAll(list);
    }

    for (final candidate in seenNapCandidates) {
      if (_lcpMatches(
        location,
        lcpId: candidate.lcpId,
        lcpName: candidate.lcpName,
      )) {
        matched.add(candidate);
      }
    }

    if (matched.length > 1) {
      matched.sort((a, b) => a.orderSequence.compareTo(b.orderSequence));
    }

    for (final entry in matched) {
      final portNum = entry.info.portNumber;
      if (portNum < 1 || portNum > total) continue;
      occupied.putIfAbsent(portNum, () => entry.info);
    }

    if (_usedPortsLookup.isNotEmpty) {
      final lcpCompact = _compact(location.lcp);
      final keys = <String>[
        if (compactLocLcpNap.isNotEmpty) compactLocLcpNap,
        if (lcpCompact.isNotEmpty && compactLocNap.isNotEmpty)
          '$lcpCompact|$compactLocNap',
      ];
      for (final key in keys) {
        final ports = _usedPortsLookup[key];
        if (ports == null) continue;
        for (final portNum in ports) {
          if (portNum < 1 || portNum > total) continue;
          occupied.putIfAbsent(
            portNum,
            () => OccupiedPortInfo(
              portNumber: portNum,
              portLabel: 'PORT ${portNum.toString().padLeft(3, '0')}',
              subscriberName: 'Assigned subscriber',
              reference: 'USED_PORTS',
              status: 'Used',
            ),
          );
        }
      }
    }

    return occupied;
  }
}

/// Builds a [NapOccupiedPortsIndex] once per list computation in O(J + S) time
/// so rendering N NAP cards is O(N + J + S) instead of O(N * (J + S)).
NapOccupiedPortsIndex buildOccupiedPortsIndex({
  List<JobOrderDto> jobs = const [],
  List<ServiceOrderDto> serviceOrders = const [],
  Map<String, Set<int>>? usedPortsLookup,
}) {
  final byLocationId = <int, List<_IndexedOccupancyRecord>>{};
  final byLcpNapCompact = <String, List<_IndexedOccupancyRecord>>{};
  final byNapCompact = <String, List<_IndexedOccupancyRecord>>{};
  final byNapNum = <int, List<_IndexedOccupancyRecord>>{};
  var seq = 0;

  void indexRecord({
    required OccupiedPortInfo info,
    int? napId,
    String? napName,
    int? lcpId,
    String? lcpName,
  }) {
    final record = _IndexedOccupancyRecord(
      orderSequence: seq++,
      info: info,
      lcpId: lcpId,
      lcpName: lcpName,
    );

    if (napId != null && napId > 0) {
      byLocationId.putIfAbsent(napId, () => []).add(record);
      byNapNum.putIfAbsent(napId, () => []).add(record);
    }

    final cleanNap = napName?.trim() ?? '';
    if (cleanNap.isNotEmpty && cleanNap != '0') {
      final compactTarget = _compact(cleanNap);
      if (compactTarget.isNotEmpty) {
        byLcpNapCompact.putIfAbsent(compactTarget, () => []).add(record);
        byNapCompact.putIfAbsent(compactTarget, () => []).add(record);
      }
      final parsedNapNum = _extractNumber(cleanNap, 'nap');
      if (parsedNapNum != null && parsedNapNum != napId) {
        byNapNum.putIfAbsent(parsedNapNum, () => []).add(record);
      }
    }
  }

  for (final job in jobs) {
    if (job.isRescheduled && !job.hasCompletedReport) continue;
    final lowerStatus = job.status.trim().toLowerCase();
    if (lowerStatus.contains('cancel')) continue;

    final portNum = parsePortNumber(job.portId);
    if (portNum == null) continue;

    indexRecord(
      info: OccupiedPortInfo(
        portNumber: portNum,
        portLabel: job.portId!.trim(),
        subscriberName: job.customerName,
        reference: job.displayTicketNumber,
        status: job.status,
      ),
      napId: job.napId,
      napName: job.nap,
      lcpId: job.lcpId,
    );
  }

  for (final order in serviceOrders) {
    if (order.isHistory) continue;
    final effNap =
        (order.newNAP?.trim().isNotEmpty == true) ? order.newNAP : order.nap;
    final effLcp =
        (order.newLCP?.trim().isNotEmpty == true) ? order.newLCP : order.lcp;
    final effPort =
        (order.newPORT?.trim().isNotEmpty == true) ? order.newPORT : order.port;

    final portNum = parsePortNumber(effPort);
    if (portNum == null) continue;

    indexRecord(
      info: OccupiedPortInfo(
        portNumber: portNum,
        portLabel: effPort!.trim(),
        subscriberName: order.fullName,
        reference: 'SO-${order.id.toString().padLeft(4, '0')}',
        status: order.supportStatus,
        isServiceOrder: true,
      ),
      napName: effNap,
      lcpName: effLcp,
    );
  }

  final normalizedLookup = <String, Set<int>>{};
  if (usedPortsLookup != null) {
    for (final entry in usedPortsLookup.entries) {
      final rawKey = entry.key.trim();
      if (rawKey.isEmpty || entry.value.isEmpty) continue;
      if (rawKey.contains('|')) {
        final parts = rawKey.split('|');
        final key =
            '${_compact(parts.first)}|${_compact(parts.sublist(1).join('|'))}';
        normalizedLookup.putIfAbsent(key, () => <int>{}).addAll(entry.value);
      } else {
        normalizedLookup
            .putIfAbsent(_compact(rawKey), () => <int>{})
            .addAll(entry.value);
      }
    }
  }

  return NapOccupiedPortsIndex._(
    byLocationId: byLocationId,
    byLcpNapCompact: byLcpNapCompact,
    byNapCompact: byNapCompact,
    byNapNum: byNapNum,
    usedPortsLookup: normalizedLookup,
  );
}

/// Resolves occupied ports for [location] using a precomputed [occupiedIndex]
/// when supplied, or scanning [jobs] and [serviceOrders] otherwise.
Map<int, OccupiedPortInfo> resolveOccupiedPorts({
  required LcpNapDto location,
  List<JobOrderDto> jobs = const [],
  List<ServiceOrderDto> serviceOrders = const [],
  NapOccupiedPortsIndex? occupiedIndex,
}) {
  if (occupiedIndex != null) {
    return occupiedIndex.occupiedFor(location);
  }
  return computeNapPortOccupancy(
    location: location,
    jobs: jobs,
    serviceOrders: serviceOrders,
  );
}

/// Computes occupied port entries (1..[location.portTotal]) by cross-referencing
/// cached [jobs] and [serviceOrders], or via a precomputed [occupiedIndex].
Map<int, OccupiedPortInfo> computeNapPortOccupancy({
  required LcpNapDto location,
  List<JobOrderDto> jobs = const [],
  List<ServiceOrderDto> serviceOrders = const [],
  NapOccupiedPortsIndex? occupiedIndex,
}) {
  if (occupiedIndex != null) {
    return occupiedIndex.occupiedFor(location);
  }
  final occupied = <int, OccupiedPortInfo>{};
  final total = location.portTotal;
  if (total <= 0) return occupied;

  for (final job in jobs) {
    if (job.isRescheduled && !job.hasCompletedReport) continue;
    final lowerStatus = job.status.trim().toLowerCase();
    if (lowerStatus.contains('cancel')) continue;

    if (!matchesNapLocation(
      location,
      napId: job.napId,
      napName: job.nap,
      lcpId: job.lcpId,
    )) {
      continue;
    }

    final portNum = parsePortNumber(job.portId);
    if (portNum == null || portNum < 1 || portNum > total) continue;

    occupied.putIfAbsent(
      portNum,
      () => OccupiedPortInfo(
        portNumber: portNum,
        portLabel: job.portId!.trim(),
        subscriberName: job.customerName,
        reference: job.displayTicketNumber,
        status: job.status,
      ),
    );
  }

  for (final order in serviceOrders) {
    /*
    if (!order.isOpen) continue;
    */
    // Gene - Nov, 30, 2026: Count non-history repair orders toward physical NAP port occupancy even while in triage (In Progress/Dispatched/Pending).
    if (order.isHistory) continue;
    final effNap =
        (order.newNAP?.trim().isNotEmpty == true) ? order.newNAP : order.nap;
    final effLcp =
        (order.newLCP?.trim().isNotEmpty == true) ? order.newLCP : order.lcp;
    final effPort =
        (order.newPORT?.trim().isNotEmpty == true) ? order.newPORT : order.port;

    if (!matchesNapLocation(
      location,
      napName: effNap,
      lcpName: effLcp,
    )) {
      continue;
    }

    final portNum = parsePortNumber(effPort);
    if (portNum == null || portNum < 1 || portNum > total) continue;

    occupied.putIfAbsent(
      portNum,
      () => OccupiedPortInfo(
        portNumber: portNum,
        portLabel: effPort!.trim(),
        subscriberName: order.fullName,
        reference: 'SO-${order.id.toString().padLeft(4, '0')}',
        status: order.supportStatus,
        isServiceOrder: true,
      ),
    );
  }

  return occupied;
}

/// Counts available (unoccupied) splitter ports on [location].
int countFreePorts(
  LcpNapDto location, {
  List<JobOrderDto> jobs = const [],
  List<ServiceOrderDto> serviceOrders = const [],
  NapOccupiedPortsIndex? occupiedIndex,
}) {
  final used = resolveOccupiedPorts(
    location: location,
    jobs: jobs,
    serviceOrders: serviceOrders,
    occupiedIndex: occupiedIndex,
  ).length;
  return (location.portTotal - used).clamp(0, location.portTotal);
}
