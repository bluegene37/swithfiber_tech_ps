// Gene - Dec, 19, 2026: native channel wrapper for Android 13+ POST_NOTIFICATIONS permission
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidNotificationPermissionService {
  static const MethodChannel _channel =
      MethodChannel('dev.genexis.swithfibertech/android_permissions');

  final Future<bool> Function()? _hasPermissionOverride;
  final Future<bool> Function()? _requestPermissionOverride;

  const AndroidNotificationPermissionService({
    Future<bool> Function()? hasPermissionOverride,
    Future<bool> Function()? requestPermissionOverride,
  })  : _hasPermissionOverride = hasPermissionOverride,
        _requestPermissionOverride = requestPermissionOverride;

  static const AndroidNotificationPermissionService instance =
      AndroidNotificationPermissionService();

  bool get _skipPlatform =>
      kIsWeb ||
      !Platform.isAndroid ||
      Platform.environment.containsKey('FLUTTER_TEST');

  Future<bool> hasPermission() async {
    if (_hasPermissionOverride != null) {
      try {
        return await _hasPermissionOverride();
      } catch (_) {
        return false;
      }
    }
    if (_skipPlatform) return true;
    try {
      return (await _channel.invokeMethod<bool>('hasNotificationPermission')) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (_requestPermissionOverride != null) {
      try {
        return await _requestPermissionOverride();
      } catch (_) {
        return false;
      }
    }
    if (_skipPlatform) return true;
    try {
      return (await _channel
              .invokeMethod<bool>('requestNotificationPermission')) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
