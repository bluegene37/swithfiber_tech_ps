import 'package:latlong2/latlong.dart';
import '../models/lcp_nap_model.dart';

/// A nearby LCP/NAP box paired with its geodesic distance and optional port counts.
class NearestNapMatch {
  final LcpNapDto nap;
  final double distanceMeters;
  final int? freePorts;
  final int? portTotal;

  const NearestNapMatch({
    required this.nap,
    required this.distanceMeters,
    this.freePorts,
    this.portTotal,
  });

  NearestNapMatch copyWith({
    int? freePorts,
    int? portTotal,
  }) =>
      NearestNapMatch(
        nap: nap,
        distanceMeters: distanceMeters,
        freePorts: freePorts ?? this.freePorts,
        portTotal: portTotal ?? this.portTotal,
      );
}

/// Pure offline-capable helper for ranking LCP/NAP boxes by distance to a GPS point.
class NearestNapFinder {
  static const Distance _distance = Distance();

  const NearestNapFinder._();

  static bool isConnectableNap(LcpNapDto loc) {
    final nap = loc.nap.trim();
    if (nap.isEmpty || nap.toUpperCase() == 'NONE') return false;
    final lcpNap = loc.lcpNap.trim().toUpperCase();
    if (lcpNap == 'NONE' || lcpNap.endsWith(' NONE')) return false;
    return true;
  }

  static List<NearestNapMatch> findNearest({
    required LatLng target,
    required Iterable<LcpNapDto> locations,
    int limit = 3,
    bool includeLcpOnly = false,
  }) {
    if (limit <= 0) return const [];
    final matches = <NearestNapMatch>[];
    for (final loc in locations) {
      if (!includeLcpOnly && !isConnectableNap(loc)) continue;
      final coords = loc.latLng;
      if (coords == null) continue;
      final meters = _distance.as(LengthUnit.Meter, target, coords);
      if (!meters.isFinite) continue;
      matches.add(NearestNapMatch(nap: loc, distanceMeters: meters));
    }
    matches.sort((a, b) {
      final cmp = a.distanceMeters.compareTo(b.distanceMeters);
      if (cmp != 0) return cmp;
      return a.nap.id.compareTo(b.nap.id);
    });
    if (matches.length <= limit) return matches;
    return matches.sublist(0, limit);
  }
}
