// Gene - Nov, 20, 2026: Added dart:convert import for JSON encoding/decoding integer ID sets in secure storage.
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../constants/app_constants.dart';
// Gene - Dec, 11, 2026: keep AppEnvironment synced when stored server URLs change
import '../utils/app_environment.dart';

/// Secure key-value storage service using platform Keychain / Keystore.
class SecureStorageService {
  static final SecureStorageService instance = SecureStorageService._internal();

  factory SecureStorageService() => instance;

  SecureStorageService._internal();

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  /// Get Bearer JWT token
  Future<String?> getToken() async {
    return await _storage.read(key: AppConstants.keyJwtToken);
  }

  /// Store Bearer JWT token
  Future<void> saveToken(String token) async {
    await _storage.write(key: AppConstants.keyJwtToken, value: token);
  }

  /// Delete Bearer JWT token
  Future<void> deleteToken() async {
    await _storage.delete(key: AppConstants.keyJwtToken);
  }

  /// Get cached serialized user session
  Future<String?> getUserSession() async {
    return await _storage.read(key: AppConstants.keyUserSession);
  }

  /// Store serialized user session
  Future<void> saveUserSession(String sessionJson) async {
    await _storage.write(key: AppConstants.keyUserSession, value: sessionJson);
  }

  /// Delete user session
  Future<void> deleteUserSession() async {
    await _storage.delete(key: AppConstants.keyUserSession);
  }

  /// Get customized Base URL if overridden in Settings
  Future<String> getBaseUrl() async {
    final customUrl = await _storage.read(key: AppConstants.keyApiBaseUrl);
    return customUrl?.trim().isNotEmpty == true
        ? customUrl!
        : AppConstants.defaultBaseUrl;
  }

  /// Save customized Base URL
  /*
  Future<void> saveBaseUrl(String url) async {
    await _storage.write(key: AppConstants.keyApiBaseUrl, value: url);
  }
  */
  // Gene - Dec, 11, 2026: update AppEnvironment when saving a custom API base URL
  Future<void> saveBaseUrl(String url) async {
    await _storage.write(key: AppConstants.keyApiBaseUrl, value: url);
    if (identical(this, SecureStorageService.instance)) {
      AppEnvironment.instance.setApiUrl(url);
    }
  }

  /// Read an arbitrary preference key.
  Future<String?> read(String key) => _storage.read(key: key);

  /// Write an arbitrary preference key.
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  // Gene - Nov, 27, 2026: Expose key deletion for clearing cached PowerSync & gateway tokens cleanly.
  /// Delete an arbitrary preference key.
  Future<void> delete(String key) => _storage.delete(key: key);

  // Gene - Nov, 20, 2026: Added safe JSON-encoded integer-set persistence helpers for unread badge state across app restarts.
  /// Reads a stored JSON integer list as a [Set<int>].
  /// Returns an empty set when absent, malformed, or when secure storage is unavailable (e.g. headless tests).
  Future<Set<int>> readIntSet(String key) async {
    try {
      final raw = await _storage.read(key: key);
      if (raw == null || raw.trim().isEmpty) return <int>{};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <int>{};
      final result = <int>{};
      for (final item in decoded) {
        if (item is int) {
          result.add(item);
        } else if (item is num) {
          result.add(item.toInt());
        } else if (item is String) {
          final parsed = int.tryParse(item.trim());
          if (parsed != null) result.add(parsed);
        }
      }
      return result;
    } catch (_) {
      return <int>{};
    }
  }

  /// Writes a [Set<int>] as a JSON integer list, capped to the most recent [maxEntries].
  /// Safely no-ops if platform storage is unavailable (e.g. headless tests).
  Future<void> writeIntSet(
    String key,
    Set<int> ids, {
    int maxEntries = 500,
  }) async {
    try {
      final list = ids.toList();
      final trimmed = list.length > maxEntries
          ? list.sublist(list.length - maxEntries)
          : list;
      await _storage.write(key: key, value: jsonEncode(trimmed));
    } catch (_) {
      // Ignored in headless test environments or if keychain/keystore write fails.
    }
  }

  /// Clear only the technician's credentials, preserving device configuration
  /// such as the API base URL, which is not a credential and must survive a
  /// logout or an expired-token 401.
  /*
  Future<void> clearCredentials() async {
    await deleteToken();
    await deleteUserSession();
  }
  */
  /*
  // Gene - Nov, 27, 2026: Also purge cached PowerSync and Gateway tokens/metadata on logout or 401.
  Future<void> clearCredentials() async {
    await deleteToken();
    await deleteUserSession();
    await delete(AppConstants.keyPowerSyncToken);
    await delete(AppConstants.keyPowerSyncGatewayToken);
    await delete(AppConstants.keyPowerSyncTokenExpiresAt);
    await delete(AppConstants.keyPowerSyncUserId);
    await delete(AppConstants.keyPowerSyncEndpoint);
  }
  */
  // Gene - Nov, 28, 2026: Clear bearer/session tokens only on 401 while keeping user_session and local SQLite intact for non-destructive re-auth; reserve full clearCredentials (including ETag & expiry) for explicit sign-out.
  /*
  Future<void> clearTokensOnly() async {
    await deleteToken();
    // Gene - Nov, 30, 2026: Clear legacy session marker alongside bearer tokens on 401/sign-out.
    await delete(AppConstants.keyLegacySessionActive);
    await delete(AppConstants.keyPowerSyncToken);
    await delete(AppConstants.keyPowerSyncGatewayToken);
    await delete(AppConstants.keyPowerSyncGatewayTokenExpiresAt);
    await delete(AppConstants.keyPowerSyncTokenExpiresAt);
  }
  */
  // Gene - Dec, 13, 2026: mark reauth_pending on 401 token clears so offline restarts keep SQLite intact
  Future<void> clearTokensOnly({bool markReauthPending = true}) async {
    await deleteToken();
    await delete(AppConstants.keyLegacySessionActive);
    await delete(AppConstants.keyPowerSyncToken);
    await delete(AppConstants.keyPowerSyncGatewayToken);
    await delete(AppConstants.keyPowerSyncGatewayTokenExpiresAt);
    await delete(AppConstants.keyPowerSyncTokenExpiresAt);
    if (markReauthPending) {
      await write(AppConstants.keyReauthPending, '1');
    } else {
      await delete(AppConstants.keyReauthPending);
    }
  }

  /*
  Future<void> clearCredentials() async {
    await clearTokensOnly();
    await deleteUserSession();
    await delete(AppConstants.keyPowerSyncUserId);
    // Gene - Dec, 13, 2026: clear numeric user ID on explicit logout or credential wipe
    await delete(AppConstants.keyPowerSyncNumericUserId);
    await delete(AppConstants.keyPowerSyncEndpoint);
    await delete(AppConstants.keyLookupsEtag);
  }

  Future<String> getPowerSyncGatewayUrl() async {
    final override =
        (await read(AppConstants.keyPowerSyncGatewayUrlOverride))?.trim();
    if (override != null && override.isNotEmpty) return override;
    return AppConstants.defaultPowerSyncGatewayUrl.trim();
  }

  Future<void> savePowerSyncGatewayUrl(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) {
      await delete(AppConstants.keyPowerSyncGatewayUrlOverride);
    } else {
      await write(AppConstants.keyPowerSyncGatewayUrlOverride, clean);
    }
  }

  /// Clear everything, including device configuration. Full factory reset.
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }
  */
  // Gene - Dec, 11, 2026: keep AppEnvironment synced on credential clear, gateway override, and full reset
  Future<void> clearCredentials() async {
    await clearTokensOnly(markReauthPending: false);
    await deleteUserSession();
    await delete(AppConstants.keyPowerSyncUserId);
    // Gene - Dec, 13, 2026: clear numeric user ID on explicit logout or credential wipe
    await delete(AppConstants.keyPowerSyncNumericUserId);
    await delete(AppConstants.keyPowerSyncEndpoint);
    await delete(AppConstants.keyLookupsEtag);
    // Gene - Dec, 13, 2026: clear subset used_ports ETag alongside full lookups ETag
    await delete(AppConstants.keyUsedPortsEtag);
    await delete(AppConstants.keyReauthPending);
    if (identical(this, SecureStorageService.instance)) {
      AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
    }
  }

  Future<String> getPowerSyncGatewayUrl() async {
    final override =
        (await read(AppConstants.keyPowerSyncGatewayUrlOverride))?.trim();
    if (override != null && override.isNotEmpty) return override;
    return AppConstants.defaultPowerSyncGatewayUrl.trim();
  }

  Future<void> savePowerSyncGatewayUrl(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) {
      await delete(AppConstants.keyPowerSyncGatewayUrlOverride);
    } else {
      await write(AppConstants.keyPowerSyncGatewayUrlOverride, clean);
    }
    if (identical(this, SecureStorageService.instance)) {
      AppEnvironment.instance.setStoredPowerSyncGatewayUrl(clean);
    }
  }

  // Gene - Dec, 11, 2026: read and write the persisted Staging/Live mode in secure storage
  Future<AppEnvironmentMode?> getEnvironmentMode() async {
    final raw = await read(AppConstants.keyAppEnvironmentMode);
    if (raw == null || raw.trim().isEmpty) return null;
    return AppEnvironmentMode.parse(raw);
  }

  Future<void> saveEnvironmentMode(AppEnvironmentMode mode) async {
    await write(AppConstants.keyAppEnvironmentMode, mode.storageValue);
  }

  /// Clear everything, including device configuration. Full factory reset.
  /*
  Future<void> clearAll() async {
    await _storage.deleteAll();
    if (identical(this, SecureStorageService.instance)) {
      AppEnvironment.instance.setApiUrl(AppConstants.defaultBaseUrl);
      AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
      AppEnvironment.instance.setStoredPowerSyncGatewayUrl(null);
    }
  }
  */
  // Gene - Dec, 11, 2026: reset AppEnvironment back to default staging mode on factory reset
  Future<void> clearAll() async {
    await _storage.deleteAll();
    if (identical(this, SecureStorageService.instance)) {
      AppEnvironment.instance.setApiUrl('');
      AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
      AppEnvironment.instance.setStoredPowerSyncGatewayUrl(null);
      await AppEnvironment.instance.restoreMode(storage: this);
    }
  }
}
