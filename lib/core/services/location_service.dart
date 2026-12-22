// Gene - Dec, 19, 2026: replace geolocator with tracelet and an app-owned GeoPosition model
// import 'package:geolocator/geolocator.dart';
import 'package:tracelet/tracelet.dart' as tl;

/// App-owned location fix value object so UI, services, and tests do not
/// depend directly on a location plugin's model type.
class GeoPosition {
  final double latitude;
  final double longitude;
  final DateTime timestamp;
  final double accuracy;
  final double altitude;
  final double altitudeAccuracy;
  final double heading;
  final double headingAccuracy;
  final double speed;
  final double speedAccuracy;
  final bool isMocked;

  GeoPosition({
    required this.latitude,
    required this.longitude,
    DateTime? timestamp,
    this.accuracy = 0.0,
    this.altitude = 0.0,
    this.altitudeAccuracy = 0.0,
    this.heading = 0.0,
    this.headingAccuracy = 0.0,
    this.speed = 0.0,
    this.speedAccuracy = 0.0,
    this.isMocked = false,
  }) : timestamp = (timestamp ?? DateTime.now().toUtc()).toUtc();

  factory GeoPosition.fromTraceletLocation(tl.Location loc) {
    final c = loc.coords;
    return GeoPosition(
      latitude: c.latitude,
      longitude: c.longitude,
      timestamp: DateTime.tryParse(loc.timestamp)?.toUtc() ?? DateTime.now().toUtc(),
      accuracy: c.accuracy,
      altitude: c.altitude,
      altitudeAccuracy: c.altitudeAccuracy,
      heading: c.heading,
      headingAccuracy: c.headingAccuracy,
      speed: c.speed,
      speedAccuracy: c.speedAccuracy,
      isMocked: loc.isMock,
    );
  }
}

/// Service to query technician device GPS location and format coordinates.
class LocationService {
  /// The shared instance. Not `final` so tests can install a stand-in and
  /// keep the device GPS out of the widget suite.
  static LocationService instance = LocationService();

  // Gene - Dec, 20, 2026: run Tracelet.ready before reading provider state on Android
  Future<void> Function()? ensureReady;

  /// Default fallback coordinates (Binangonan, Rizal plant center)
  static const double fallbackLat = 14.469586;
  static const double fallbackLng = 121.195615;

  /// Check whether location services are enabled and permissions are granted.
  /*
  Future<bool> checkPermission() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return false;
      }

      if (permission == LocationPermission.deniedForever) return false;

      return true;
    } catch (_) {
      return false;
    }
  }

  Position? _lastKnownPosition;
  Position? get lastKnownPosition => _lastKnownPosition;

  /// Get the current position, falling back to the last known position or null.
  Future<Position?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final hasPerm = await checkPermission();
      if (!hasPerm) {
        final pos = await Geolocator.getLastKnownPosition();
        if (pos != null) _lastKnownPosition = pos;
        return pos;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
      );
      _lastKnownPosition = pos;
      return pos;
    } catch (_) {
      try {
        final pos = await Geolocator.getLastKnownPosition();
        if (pos != null) _lastKnownPosition = pos;
        return pos;
      } catch (_) {
        return null;
      }
    }
  }

  /// Calculate distance in meters between two lat/lng pairs.
  double distanceBetween({
    required double startLat,
    required double startLng,
    required double endLat,
    required double endLng,
  }) {
    return Geolocator.distanceBetween(startLat, startLng, endLat, endLng);
  }
  */
  // Gene - Dec, 19, 2026: query location access, fixes, and distances through tracelet
  Future<bool> checkPermission() async {
    try {
      // Gene - Dec, 20, 2026: wait for Tracelet.ready so getProviderState doesn't return empty false
      await ensureReady?.call();
      final provider = await tl.Tracelet.getProviderState();
      if (!provider.enabled) return false;

      var auth = await tl.Tracelet.getLocationAuthorization();
      if (auth == tl.AuthorizationStatus.notDetermined ||
          auth == tl.AuthorizationStatus.denied) {
        auth = await tl.Tracelet.requestLocationAuthorization();
      }

      return auth == tl.AuthorizationStatus.whenInUse ||
          auth == tl.AuthorizationStatus.always;
    } catch (_) {
      return false;
    }
  }

  GeoPosition? _lastKnownPosition;
  GeoPosition? get lastKnownPosition => _lastKnownPosition;

  /// Keeps the cached position fresh when background tracking receives a fix.
  void recordExternalPosition(GeoPosition position) {
    _lastKnownPosition = position;
  }

  /// Get the current position, falling back to the last known position or null.
  Future<GeoPosition?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final hasPerm = await checkPermission();
      if (!hasPerm) {
        final loc = await tl.Tracelet.getLastKnownLocation(persist: false);
        if (loc != null) {
          final pos = GeoPosition.fromTraceletLocation(loc);
          _lastKnownPosition = pos;
          return pos;
        }
        return _lastKnownPosition;
      }

      final loc = await tl.Tracelet.getCurrentPosition(
        desiredAccuracy: tl.DesiredAccuracy.high,
        timeout: timeout.inSeconds.clamp(1, 30),
        persist: false,
      );
      final pos = GeoPosition.fromTraceletLocation(loc);
      _lastKnownPosition = pos;
      return pos;
    } catch (_) {
      try {
        final loc = await tl.Tracelet.getLastKnownLocation(persist: false);
        if (loc != null) {
          final pos = GeoPosition.fromTraceletLocation(loc);
          _lastKnownPosition = pos;
          return pos;
        }
        return _lastKnownPosition;
      } catch (_) {
        return _lastKnownPosition;
      }
    }
  }

  /// Calculate distance in meters between two lat/lng pairs.
  double distanceBetween({
    required double startLat,
    required double startLng,
    required double endLat,
    required double endLng,
  }) {
    return tl.GeoUtils.haversine(startLat, startLng, endLat, endLng);
  }

  /// Format distance for human-friendly display (e.g. "85 m" or "1.4 km").
  // Gene - Dec, 2, 2026: clamp 100+ km distances to >99 km so list cards never wrap mid-decimal
  /*
  String formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.toStringAsFixed(0)} m';
    }
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }
  */
  String formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.toStringAsFixed(0)} m';
    }
    final km = meters / 1000;
    if (km >= 100) {
      return '>99 km';
    }
    return '${km.toStringAsFixed(1)} km';
  }

  // Gene - Dec, 2, 2026: join address, barangay, and city while skipping duplicate segment repeats
  static String formatDisplayPlace(
    String? address, {
    String? barangay,
    String? city,
  }) {
    final segments = <String>[];
    final seenTokens = <String>{};

    String stripBarangayPrefix(String value) => value
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^(?:brgy\.?|barangay)\s+'), '')
        .trim();

    void addPart(String? raw) {
      final clean = raw?.trim() ?? '';
      if (clean.isEmpty) return;
      final token = clean.toLowerCase();
      final core = stripBarangayPrefix(clean);
      if (seenTokens.contains(token) || (core.isNotEmpty && seenTokens.contains(core))) {
        return;
      }
      final prefixPattern = core.isNotEmpty
          ? RegExp(
              '(?:^|[\\s,])(?:brgy\\.?|barangay)\\s+${RegExp.escape(core)}\$',
              caseSensitive: false,
            )
          : null;
      final alreadyCovered = segments.any(
        (existing) => existing.toLowerCase().split(',').any((sub) {
          final subTrim = sub.trim();
          final subCore = stripBarangayPrefix(subTrim);
          if (subTrim == token || (core.isNotEmpty && subCore == core)) {
            return true;
          }
          return prefixPattern != null && prefixPattern.hasMatch(subTrim);
        }),
      );
      if (alreadyCovered) return;
      seenTokens.add(token);
      if (core.isNotEmpty) seenTokens.add(core);
      segments.add(clean);
    }

    addPart(address);
    addPart(barangay);
    addPart(city);
    return segments.join(', ');
  }

  /// Convert decimal degrees to DMS string (e.g. 14°28'10.5" N, 121°11'44.2" E).
  String formatDms(double lat, double lng) {
    final latRef = lat >= 0 ? 'N' : 'S';
    final lngRef = lng >= 0 ? 'E' : 'W';

    String toDms(double val) {
      final absVal = val.abs();
      final deg = absVal.floor();
      final minVal = (absVal - deg) * 60;
      final min = minVal.floor();
      final sec = (minVal - min) * 60;
      return '$deg°$min\'${sec.toStringAsFixed(1)}"';
    }

    return '${toDms(lat)} $latRef, ${toDms(lng)} $lngRef';
  }
}
