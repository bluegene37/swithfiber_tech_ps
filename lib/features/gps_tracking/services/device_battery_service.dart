import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot of device battery level and charging state attached to GPS pings.
class DeviceBatterySnapshot {
  final int? batteryPct;
  final bool isCharging;

  const DeviceBatterySnapshot({
    this.batteryPct,
    this.isCharging = false,
  });

  static const DeviceBatterySnapshot empty = DeviceBatterySnapshot();
}

/// Reads native Android/iOS battery percentage and charging status via a
/// lightweight `MethodChannel` without introducing extra plugin dependencies.
class DeviceBatteryService {
  static const MethodChannel _channel =
      MethodChannel('dev.genexis.swithfibertech/device_battery');

  final Future<DeviceBatterySnapshot> Function()? _reader;

  const DeviceBatteryService({
    Future<DeviceBatterySnapshot> Function()? reader,
  }) : _reader = reader;

  static const DeviceBatteryService instance = DeviceBatteryService();

  Future<DeviceBatterySnapshot> readBattery() async {
    if (_reader != null) {
      try {
        return await _reader();
      } catch (_) {
        return DeviceBatterySnapshot.empty;
      }
    }
    if (kIsWeb) return DeviceBatterySnapshot.empty;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getBatteryInfo');
      if (raw == null) return DeviceBatterySnapshot.empty;
      final levelRaw = raw['batteryPct'];
      int? pct;
      if (levelRaw is int) {
        pct = levelRaw;
      } else if (levelRaw is num) {
        pct = levelRaw.round();
      }
      if (pct != null && (pct < 0 || pct > 100)) {
        pct = pct < 0 ? null : 100;
      }
      final charging = raw['isCharging'] == true;
      return DeviceBatterySnapshot(batteryPct: pct, isCharging: charging);
    } catch (_) {
      return DeviceBatterySnapshot.empty;
    }
  }
}
