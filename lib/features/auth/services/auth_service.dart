// Gene - Dec, 20, 2026: import Options so profile reads can suppress session wipes on 401
import 'package:dio/dio.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/network/api_client.dart';
// Gene - Dec, 13, 2026: import ApiException for 429 rate-limit handling on legacy login
import '../../../core/network/network_exceptions.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/sync/powersync_gateway_client.dart';
// Gene - Dec, 11, 2026: sync dynamic PowerSync endpoint updates into AppEnvironment
import '../../../core/utils/app_environment.dart';
// Gene - Dec, 13, 2026: import team summary type for session persistence
import '../../teams/models/team_models.dart';
import '../models/user_model.dart';

/// Raised when `POST /api/Auth/login` answers HTTP 429 (`RATE_LIMITED`).
class RateLimitedAuthException implements Exception {
  final String message;
  final int retryAfterSeconds;

  const RateLimitedAuthException({
    required this.message,
    required this.retryAfterSeconds,
  });

  @override
  String toString() => message;
}

/// Authentication service for field technician login and session management.
class AuthService {
  final ApiClient _api;
  final SecureStorageService _storage;
  // Gene - Nov, 27, 2026: Optional PowerSyncGatewayClient to acquire RS256 gateway/PowerSync tokens and canonical lowercase email on login.
  final PowerSyncGatewayClient _gateway;
  // Gene - Dec, 13, 2026: optional callback so AuthSignals updates when refresh returns updated teams or numericUserId
  void Function(UserModel updatedUser)? onSessionRefreshed;

  AuthService({
    ApiClient? api,
    SecureStorageService? storage,
    PowerSyncGatewayClient? gatewayClient,
    this.onSessionRefreshed,
  })  : _api = api ?? ApiClient.instance,
        _storage = storage ?? SecureStorageService.instance,
        _gateway = gatewayClient ?? PowerSyncGatewayClient();

  /// Authenticate a technician with their account username and password.
  /*
  Future<UserModel> login({
    required String username,
    required String password,
  }) async {
  ...
    return user;
  }
  */
  // Gene - Nov, 28, 2026: Use RS256 PowerSync Gateway POST /api/Auth/login as authoritative when user profile is returned, persist tokenExpiresAt, and expose POST /api/Auth/refresh.
  /*
  Future<void> _persistGatewayTokens(
    GatewayLoginResult gwResult, {
    bool alsoSaveAsJwt = false,
  }) async {
    // Gene - Dec, 13, 2026: clear pending reauth flag once fresh gateway tokens are saved
    await _storage.delete(AppConstants.keyReauthPending);
    if (gwResult.sessionToken.isNotEmpty) {
      await _storage.write(
        AppConstants.keyPowerSyncGatewayToken,
        gwResult.sessionToken,
      );
      if (alsoSaveAsJwt) {
        await _storage.saveToken(gwResult.sessionToken);
      }
    }
    if (gwResult.tokenExpiresAt != null) {
      await _storage.write(
        AppConstants.keyPowerSyncGatewayTokenExpiresAt,
        gwResult.tokenExpiresAt!.toUtc().toIso8601String(),
      );
    }
    final ps = gwResult.powerSync;
    if (ps != null) {
      if (ps.token.isNotEmpty) {
        await _storage.write(AppConstants.keyPowerSyncToken, ps.token);
      }
      if (ps.expiresAt != null) {
        await _storage.write(
          AppConstants.keyPowerSyncTokenExpiresAt,
          ps.expiresAt!.toUtc().toIso8601String(),
        );
      }
      if (ps.userId.isNotEmpty) {
        await _storage.write(AppConstants.keyPowerSyncUserId, ps.userId);
      }
      if (ps.endpoint.isNotEmpty) {
        await _storage.write(
          AppConstants.keyPowerSyncEndpoint,
          ps.endpoint,
        );
      }
    }
  }

  Future<UserModel> login({
    required String username,
    required String password,
  }) async {
    GatewayLoginResult? gwResult;
    if (_gateway.hasBaseUrl) {
      try {
        gwResult = await _gateway.login(
          username: username.trim(),
          password: password,
        );
        final rawMap = gwResult.rawJson;
        final gwUserJson = rawMap['user'] is Map<String, dynamic>
            ? rawMap['user'] as Map<String, dynamic>
            : rawMap;
        final hasUserFields = gwUserJson['id'] != null &&
            (gwUserJson['username'] != null || gwUserJson['fname'] != null);
        if (hasUserFields) {
          var gwUser = UserModel.fromJson(gwUserJson);
          if (!gwUser.active) {
            throw Exception(
              'Your technician account is inactive. Please contact Dispatch.',
            );
          }
          final resolvedEmail = gwResult.email ?? gwResult.powerSync?.userId;
          if (gwUser.email.trim().isEmpty &&
              resolvedEmail != null &&
              resolvedEmail.isNotEmpty) {
            gwUser = UserModel(
              id: gwUser.id,
              username: gwUser.username,
              fname: gwUser.fname,
              lname: gwUser.lname,
              email: resolvedEmail,
              accessLevelId: gwUser.accessLevelId,
              active: gwUser.active,
              menus: gwUser.menus,
              contactNumber: gwUser.contactNumber,
              address: gwUser.address,
            );
          }
          await _persistGatewayTokens(gwResult, alsoSaveAsJwt: true);
          await _storage.saveUserSession(gwUser.toRawJson());
          return gwUser;
        }
      } on PowerSyncUploadException catch (e) {
        // Gene - Nov, 28, 2026: Propagate 429 RATE_LIMITED cleanly with retryAfterSeconds instead of falling back to /Users/login.
        if (e.isRateLimited) {
          final retry = (e.retryAfterSeconds ?? 60).clamp(1, 3600);
          throw RateLimitedAuthException(
            message: e.message.isNotEmpty
                ? e.message
                : 'Too many sign-in attempts. Please wait ${retry}s.',
            retryAfterSeconds: retry,
          );
        }
        if (e.isUnauthorized || e.statusCode == 400 || e.statusCode == 403) {
          throw Exception(e.message);
        }
      } catch (e) {
        if (e is RateLimitedAuthException) rethrow;
        if (e.toString().contains('inactive')) rethrow;
      }
    }

    final response = await _api.post(
      '/Users/login',
      data: {
        'username': username.trim(),
        'password': password,
      },
    );

    final data = response.data;
    if (data == null) {
      throw Exception('Empty response from authentication server.');
    }

    final rawUser = data is Map<String, dynamic> && data['user'] != null
        ? data['user']
        : data;

    if (rawUser is! Map<String, dynamic>) {
      throw Exception('Invalid user data returned from authentication server.');
    }

    var user = UserModel.fromJson(rawUser);

    if (!user.active) {
      throw Exception(
          'Your technician account is inactive. Please contact Dispatch.');
    }

    final token = data is Map<String, dynamic>
        ? (data['token'] ?? data['accessToken'] ?? '')
        : '';

    /*
    if (token.toString().isNotEmpty) {
      await _storage.saveToken(token.toString());
    }
    */
    // Gene - Nov, 30, 2026: Mark legacy tokenless /Users/login sessions when PowerSync Gateway is disabled so cold-start offline/online restarts restore valid sessions without writing fake JWTs.
    if (token.toString().isNotEmpty) {
      await _storage.saveToken(token.toString());
      await _storage.delete(AppConstants.keyLegacySessionActive);
    } else if (!_gateway.hasBaseUrl) {
      await _storage.write(AppConstants.keyLegacySessionActive, '1');
    }

    if (_gateway.hasBaseUrl) {
      try {
        gwResult ??= await _gateway.login(
          username: username.trim(),
          password: password,
        );
        await _persistGatewayTokens(
          gwResult,
          alsoSaveAsJwt: token.toString().isEmpty,
        );
        final resolvedEmail = gwResult.email ?? gwResult.powerSync?.userId;
        if (user.email.trim().isEmpty &&
            resolvedEmail != null &&
            resolvedEmail.isNotEmpty) {
          user = UserModel(
            id: user.id,
            username: user.username,
            fname: user.fname,
            lname: user.lname,
            email: resolvedEmail,
            accessLevelId: user.accessLevelId,
            active: user.active,
            menus: user.menus,
            contactNumber: user.contactNumber,
            address: user.address,
          );
        }
      } catch (_) {
        // Non-fatal: PowerSyncBackendConnector will refresh/mint as needed.
      }
    }

    await _storage.saveUserSession(user.toRawJson());

    return user;
  }
  */
  // Gene - Dec, 5, 2026: wipe stale tokens before saving new login and avoid silent tokenless fallback in Gateway mode
  /*
  Future<void> _clearStaleSyncTokens() async {
    await _storage.clearTokensOnly();
    await _storage.delete(AppConstants.keyPowerSyncUserId);
    await _storage.delete(AppConstants.keyPowerSyncEndpoint);
  }
  */
  // Gene - Dec, 11, 2026: clear dynamic PowerSync endpoint from AppEnvironment on token wipe
  Future<void> _clearStaleSyncTokens() async {
    await _storage.clearTokensOnly(markReauthPending: false);
    await _storage.delete(AppConstants.keyReauthPending);
    await _storage.delete(AppConstants.keyPowerSyncUserId);
    // Gene - Dec, 13, 2026: clear cached numericUserId when switching accounts or clearing sync tokens
    await _storage.delete(AppConstants.keyPowerSyncNumericUserId);
    await _storage.delete(AppConstants.keyPowerSyncEndpoint);
    if (identical(_storage, SecureStorageService.instance)) {
      AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
    }
  }

  /*
  UserModel _withResolvedEmail(UserModel user, String? resolvedEmail) {
    final cleanEmail = resolvedEmail?.trim() ?? '';
    if (user.email.trim().isNotEmpty || cleanEmail.isEmpty) return user;
    return UserModel(
      id: user.id,
      username: user.username,
      fname: user.fname,
      lname: user.lname,
      email: cleanEmail,
      accessLevelId: user.accessLevelId,
      active: user.active,
      menus: user.menus,
      contactNumber: user.contactNumber,
      address: user.address,
    );
  }
  */
  // Gene - Dec, 13, 2026: merge email, numericUserId, and active teams from gateway login/refresh onto UserModel
  UserModel _mergeGatewayUser(
    UserModel user,
    GatewayLoginResult? gwResult, {
    bool replaceTeamsWhenPresent = false,
  }) {
    final candidateEmail =
        (gwResult?.email ?? gwResult?.powerSync?.userId)?.trim() ?? '';
    final effectiveEmail =
        user.email.trim().isNotEmpty ? user.email.trim() : candidateEmail;

    final psNumericId = gwResult?.powerSync?.numericUserId;
    final resolvedNumericId = (psNumericId != null && psNumericId > 0)
        ? psNumericId
        : (user.effectiveNumericUserId > 0 ? user.effectiveNumericUserId : null);

    final hasTeamsKey = gwResult?.rawJson.containsKey('teams') == true ||
        (gwResult?.rawJson['user'] is Map &&
            (gwResult!.rawJson['user'] as Map).containsKey('teams'));
    final gwTeams = gwResult?.teams ?? const <UserTeamSummary>[];
    final List<UserTeamSummary> resolvedTeams;
    if (replaceTeamsWhenPresent && hasTeamsKey) {
      resolvedTeams = gwTeams;
    } else if (gwTeams.isNotEmpty) {
      resolvedTeams = gwTeams;
    } else {
      resolvedTeams = user.teams;
    }

    return user.copyWith(
      id: user.id > 0 ? user.id : (resolvedNumericId ?? 0),
      numericUserId: resolvedNumericId,
      email: effectiveEmail,
      teams: resolvedTeams,
    );
  }

  Future<void> _persistGatewayTokens(
    GatewayLoginResult gwResult, {
    bool alsoSaveAsJwt = false,
  }) async {
    // Gene - Dec, 13, 2026: clear pending reauth flag once fresh gateway tokens are saved
    await _storage.delete(AppConstants.keyReauthPending);
    if (gwResult.sessionToken.isNotEmpty) {
      await _storage.write(
        AppConstants.keyPowerSyncGatewayToken,
        gwResult.sessionToken,
      );
      if (alsoSaveAsJwt) {
        await _storage.saveToken(gwResult.sessionToken);
      }
    } else {
      await _storage.delete(AppConstants.keyPowerSyncGatewayToken);
    }
    if (gwResult.tokenExpiresAt != null) {
      await _storage.write(
        AppConstants.keyPowerSyncGatewayTokenExpiresAt,
        gwResult.tokenExpiresAt!.toUtc().toIso8601String(),
      );
    } else {
      await _storage.delete(AppConstants.keyPowerSyncGatewayTokenExpiresAt);
    }
    /*
    final ps = gwResult.powerSync;
    if (ps == null) {
      await _storage.delete(AppConstants.keyPowerSyncToken);
      await _storage.delete(AppConstants.keyPowerSyncTokenExpiresAt);
      await _storage.delete(AppConstants.keyPowerSyncUserId);
      await _storage.delete(AppConstants.keyPowerSyncEndpoint);
      return;
    }
    */
    // Gene - Dec, 11, 2026: clear AppEnvironment PowerSync endpoint when login omits powersync payload
    final ps = gwResult.powerSync;
    if (ps == null) {
      await _storage.delete(AppConstants.keyPowerSyncToken);
      await _storage.delete(AppConstants.keyPowerSyncTokenExpiresAt);
      await _storage.delete(AppConstants.keyPowerSyncUserId);
      // Gene - Dec, 13, 2026: clear stored numericUserId when powersync section is absent
      await _storage.delete(AppConstants.keyPowerSyncNumericUserId);
      await _storage.delete(AppConstants.keyPowerSyncEndpoint);
      if (identical(_storage, SecureStorageService.instance)) {
        AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
      }
      return;
    }
    if (ps.token.isNotEmpty) {
      await _storage.write(AppConstants.keyPowerSyncToken, ps.token);
    } else {
      await _storage.delete(AppConstants.keyPowerSyncToken);
    }
    if (ps.expiresAt != null) {
      await _storage.write(
        AppConstants.keyPowerSyncTokenExpiresAt,
        ps.expiresAt!.toUtc().toIso8601String(),
      );
    } else {
      await _storage.delete(AppConstants.keyPowerSyncTokenExpiresAt);
    }
    final normalizedUserId = ps.userId.trim().isNotEmpty
        ? ps.userId.trim().toLowerCase()
        : (gwResult.email?.trim().toLowerCase() ?? '');
    if (normalizedUserId.isNotEmpty) {
      await _storage.write(AppConstants.keyPowerSyncUserId, normalizedUserId);
    } else {
      await _storage.delete(AppConstants.keyPowerSyncUserId);
    }
    // Gene - Dec, 13, 2026: save powersync.numericUserId from login and refresh payloads
    if (ps.numericUserId != null && ps.numericUserId! > 0) {
      await _storage.write(
        AppConstants.keyPowerSyncNumericUserId,
        ps.numericUserId.toString(),
      );
    } else {
      await _storage.delete(AppConstants.keyPowerSyncNumericUserId);
    }
    /*
    if (ps.endpoint.isNotEmpty) {
      await _storage.write(
        AppConstants.keyPowerSyncEndpoint,
        ps.endpoint,
      );
    } else {
      await _storage.delete(AppConstants.keyPowerSyncEndpoint);
    }
    */
    // Gene - Dec, 11, 2026: update AppEnvironment with the PowerSync endpoint returned at login
    if (ps.endpoint.trim().isNotEmpty) {
      final cleanEndpoint = ps.endpoint.trim();
      await _storage.write(
        AppConstants.keyPowerSyncEndpoint,
        cleanEndpoint,
      );
      if (identical(_storage, SecureStorageService.instance)) {
        AppEnvironment.instance.setStoredPowerSyncEndpoint(cleanEndpoint);
      }
    } else {
      await _storage.delete(AppConstants.keyPowerSyncEndpoint);
      if (identical(_storage, SecureStorageService.instance)) {
        AppEnvironment.instance.setStoredPowerSyncEndpoint(null);
      }
    }
  }

  Future<UserModel> login({
    required String username,
    required String password,
  }) async {
    GatewayLoginResult? gwResult;
    Object? gatewayError;
    // Gene - Dec, 13, 2026: track gateway login attempts so one login action never calls POST /api/Auth/login twice
    var attemptedGatewayLogin = false;
    if (_gateway.hasBaseUrl) {
      attemptedGatewayLogin = true;
      try {
        gwResult = await _gateway.login(
          username: username.trim(),
          password: password,
        );
        final rawMap = gwResult.rawJson;
        final gwUserJson = rawMap['user'] is Map<String, dynamic>
            ? rawMap['user'] as Map<String, dynamic>
            : rawMap;
        final hasUserFields = gwUserJson['id'] != null &&
            (gwUserJson['username'] != null || gwUserJson['fname'] != null);
        if (hasUserFields) {
          var gwUser = UserModel.fromJson(gwUserJson);
          if (!gwUser.active) {
            throw Exception(
              'Your technician account is inactive. Please contact Dispatch.',
            );
          }
          /*
          gwUser = _withResolvedEmail(
            gwUser,
            gwResult.email ?? gwResult.powerSync?.userId,
          );
          */
          // Gene - Dec, 13, 2026: attach v14 teams and numericUserId immediately on gateway login
          gwUser = _mergeGatewayUser(
            gwUser,
            gwResult,
            replaceTeamsWhenPresent: true,
          );
          await _clearStaleSyncTokens();
          await _persistGatewayTokens(gwResult, alsoSaveAsJwt: true);
          await _storage.saveUserSession(gwUser.toRawJson());
          return gwUser;
        }
      } on PowerSyncUploadException catch (e) {
        gatewayError = e;
        // Gene - Nov, 28, 2026: Propagate 429 RATE_LIMITED cleanly with retryAfterSeconds instead of falling back to /Users/login.
        if (e.isRateLimited) {
          final retry = (e.retryAfterSeconds ?? 60).clamp(1, 3600);
          throw RateLimitedAuthException(
            message: e.message.isNotEmpty
                ? e.message
                : 'Too many sign-in attempts. Please wait ${retry}s.',
            retryAfterSeconds: retry,
          );
        }
        if (e.isUnauthorized || e.statusCode == 400 || e.statusCode == 403) {
          throw Exception(e.message);
        }
      } catch (e) {
        if (e is RateLimitedAuthException) rethrow;
        if (e.toString().contains('inactive')) rethrow;
        gatewayError = e;
      }
    }

    // Gene - Dec, 13, 2026: convert 429 RATE_LIMITED from legacy login into RateLimitedAuthException without looping
    late final dynamic response;
    try {
      response = await _api.post(
        '/Users/login',
        data: {
          'username': username.trim(),
          'password': password,
        },
      );
    } on ApiException catch (e) {
      if (e.isRateLimited) {
        final retry = (e.retryAfterSeconds ?? 60).clamp(1, 3600);
        throw RateLimitedAuthException(
          message: e.message.isNotEmpty
              ? e.message
              : 'Too many sign-in attempts. Please wait ${retry}s.',
          retryAfterSeconds: retry,
        );
      }
      rethrow;
    }

    final data = response.data;
    if (data == null) {
      throw Exception('Empty response from authentication server.');
    }

    final rawUser = data is Map<String, dynamic> && data['user'] != null
        ? data['user']
        : data;

    if (rawUser is! Map<String, dynamic>) {
      throw Exception('Invalid user data returned from authentication server.');
    }

    var user = UserModel.fromJson(rawUser);

    if (!user.active) {
      throw Exception(
          'Your technician account is inactive. Please contact Dispatch.');
    }

    final token = (data is Map<String, dynamic>
            ? (data['token'] ?? data['accessToken'] ?? '')
            : '')
        .toString()
        .trim();

    if (_gateway.hasBaseUrl && gwResult == null && !attemptedGatewayLogin) {
      try {
        gwResult = await _gateway.login(
          username: username.trim(),
          password: password,
        );
      } on PowerSyncUploadException catch (e) {
        gatewayError ??= e;
        if (e.isRateLimited) {
          final retry = (e.retryAfterSeconds ?? 60).clamp(1, 3600);
          throw RateLimitedAuthException(
            message: e.message.isNotEmpty
                ? e.message
                : 'Too many sign-in attempts. Please wait ${retry}s.',
            retryAfterSeconds: retry,
          );
        }
        if (e.isUnauthorized || e.statusCode == 400 || e.statusCode == 403) {
          throw Exception(e.message);
        }
      } catch (e) {
        gatewayError ??= e;
      }
    }

    if (_gateway.hasBaseUrl && gwResult == null && token.isEmpty) {
      await _clearStaleSyncTokens();
      final detail = gatewayError is PowerSyncUploadException &&
              gatewayError.message.trim().isNotEmpty
          ? ' (${gatewayError.message.trim()})'
          : '';
      throw Exception(
        'Could not connect to sync server$detail. Check your internet connection and try again.',
      );
    }

    await _clearStaleSyncTokens();

    if (token.isNotEmpty) {
      await _storage.saveToken(token);
      await _storage.delete(AppConstants.keyLegacySessionActive);
    } else if (!_gateway.hasBaseUrl) {
      await _storage.write(AppConstants.keyLegacySessionActive, '1');
    }

    if (_gateway.hasBaseUrl && gwResult != null) {
      await _persistGatewayTokens(
        gwResult,
        alsoSaveAsJwt: token.isEmpty,
      );
      /*
      user = _withResolvedEmail(
        user,
        gwResult.email ?? gwResult.powerSync?.userId,
      );
      */
      // Gene - Dec, 13, 2026: attach v14 teams and numericUserId when legacy login pairs with gateway login
      user = _mergeGatewayUser(
        user,
        gwResult,
        replaceTeamsWhenPresent: true,
      );
    } else if (user.numericUserId == null && user.id > 0) {
      user = user.copyWith(numericUserId: user.id);
    }

    await _storage.saveUserSession(user.toRawJson());

    return user;
  }

  Future<GatewayLoginResult?>? _refreshInFlight;

  /// Refreshes the Gateway session & RS256 PowerSync token via `POST /api/Auth/refresh`.
  Future<GatewayLoginResult?> refreshGatewaySession() async {
    if (!_gateway.hasBaseUrl) return null;
    /*
    final bearer =
        (await _storage.read(AppConstants.keyPowerSyncGatewayToken))?.trim() ??
            (await _storage.getToken())?.trim() ??
            '';
    */
    // Gene - Dec, 13, 2026: fall back to JWT token when stored gateway token is empty
    final gwBearer =
        (await _storage.read(AppConstants.keyPowerSyncGatewayToken))?.trim() ??
            '';
    final jwtBearer = (await _storage.getToken())?.trim() ?? '';
    final bearer = gwBearer.isNotEmpty ? gwBearer : jwtBearer;
    if (bearer.isEmpty) return null;
    final refreshed = await _gateway.refreshSession(bearerToken: bearer);
    await _persistGatewayTokens(refreshed, alsoSaveAsJwt: true);
    // Gene - Dec, 13, 2026: persist refreshed v14 teams and numericUserId into stored session
    await _updateStoredSessionFromGateway(refreshed);
    return refreshed;
  }

  Future<void> _updateStoredSessionFromGateway(
    GatewayLoginResult gwResult,
  ) async {
    final existingJson = await _storage.getUserSession();
    if (existingJson == null || existingJson.trim().isEmpty) return;
    try {
      final existing = UserModel.fromRawJson(existingJson);
      final updated = _mergeGatewayUser(
        existing,
        gwResult,
        replaceTeamsWhenPresent: true,
      );
      await _storage.saveUserSession(updated.toRawJson());
      onSessionRefreshed?.call(updated);
    } catch (_) {}
  }

  // Gene - Dec, 13, 2026: single-flight proactive POST /api/Auth/refresh when less than 15 minutes remain
  Future<GatewayLoginResult?> refreshSessionIfExpiringSoon({
    Duration threshold = const Duration(minutes: 15),
    bool force = false,
  }) {
    if (!_gateway.hasBaseUrl) return Future.value(null);
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        if (!force) {
          final nowUtc = DateTime.now().toUtc();
          final gwExpStr = await _storage
              .read(AppConstants.keyPowerSyncGatewayTokenExpiresAt);
          final psExpStr =
              await _storage.read(AppConstants.keyPowerSyncTokenExpiresAt);
          final gwExp = gwExpStr == null ? null : DateTime.tryParse(gwExpStr);
          final psExp = psExpStr == null ? null : DateTime.tryParse(psExpStr);
          final gwSoon = gwExp != null && gwExp.isBefore(nowUtc.add(threshold));
          final psSoon = psExp != null && psExp.isBefore(nowUtc.add(threshold));
          if (!gwSoon && !psSoon) {
            return null;
          }
        }
        return await refreshGatewaySession();
      } catch (_) {
        // Offline or transient error: keep existing session and local SQLite intact.
        return null;
      } finally {
        _refreshInFlight = null;
      }
    }();
    _refreshInFlight = future;
    return future;
  }

  // Gene - Dec, 13, 2026: expose whether an earlier 401 left re-auth pending across a cold restart
  Future<bool> hasReauthPending() async =>
      (await _storage.read(AppConstants.keyReauthPending))?.trim() == '1';

  /// Restore active technician session from local storage on app start
  /*
  Future<UserModel?> restoreSession() async {
    try {
      final userJson = await _storage.getUserSession();
      if (userJson != null && userJson.isNotEmpty) {
        return UserModel.fromRawJson(userJson);
      }
    } catch (_) {
      await _storage.clearCredentials();
    }
    return null;
  }
  */
  // Gene - Nov, 28, 2026: Require at least one valid stored bearer token when restoring a session so orphaned iOS/Android backups cannot leave the app stuck on an empty authenticated shell.
  Future<UserModel?> restoreSession() async {
    try {
      final userJson = await _storage.getUserSession();
      if (userJson == null || userJson.isEmpty) {
        return null;
      }

      /*
      final jwt = (await _storage.getJwtToken())?.trim() ?? '';
      */
      // Gene - Nov, 28, 2026: Use SecureStorageService.getToken() for reading stored JWT bearer token.
      final jwt = (await _storage.getToken())?.trim() ?? '';
      final gwToken =
          (await _storage.read(AppConstants.keyPowerSyncGatewayToken))
                  ?.trim() ??
              '';
      final psToken =
          (await _storage.read(AppConstants.keyPowerSyncToken))?.trim() ?? '';
      // Gene - Nov, 30, 2026: Permit legacy tokenless /Users/login sessions marked at sign-in to restore across cold-starts and offline launches.
      final legacySession = !_gateway.hasBaseUrl &&
          ((await _storage.read(AppConstants.keyLegacySessionActive))
                  ?.trim() ==
              '1');
      // Gene - Dec, 13, 2026: restore cached user into reauth prompt instead of wiping credentials if 401 happened before an offline restart
      final reauthPending = await hasReauthPending();
      /*
      if (jwt.isEmpty && gwToken.isEmpty && psToken.isEmpty) {
      */
      if (jwt.isEmpty &&
          gwToken.isEmpty &&
          psToken.isEmpty &&
          !legacySession &&
          !reauthPending) {
        await _storage.clearCredentials();
        return null;
      }

      var user = UserModel.fromRawJson(userJson);
      if (user.email.trim().isEmpty) {
        final storedUserId =
            (await _storage.read(AppConstants.keyPowerSyncUserId))?.trim() ??
                '';
        if (storedUserId.isNotEmpty) {
          /*
          user = UserModel(
            id: user.id,
            username: user.username,
            fname: user.fname,
            lname: user.lname,
            email: storedUserId,
            accessLevelId: user.accessLevelId,
            active: user.active,
            menus: user.menus,
            contactNumber: user.contactNumber,
            address: user.address,
          );
          */
          // Gene - Dec, 13, 2026: keep numericUserId and teams when filling missing email on cold start
          user = user.copyWith(email: storedUserId);
        }
      }
      // Gene - Dec, 13, 2026: restore stored numericUserId fallback if session JSON predates v14
      if (user.numericUserId == null || user.numericUserId! <= 0) {
        final storedNumeric = int.tryParse(
          (await _storage.read(AppConstants.keyPowerSyncNumericUserId))
                  ?.trim() ??
              '',
        );
        final fallbackNumeric =
            (storedNumeric != null && storedNumeric > 0)
                ? storedNumeric
                : (user.id > 0 ? user.id : null);
        if (fallbackNumeric != null) {
          user = user.copyWith(numericUserId: fallbackNumeric);
        }
      }
      return user;
    } catch (_) {
      await _storage.clearCredentials();
    }
    return null;
  }

  /// Fetch the technician's full profile.
  ///
  /// The login response carries only name, username and access level; contact
  /// number, address and email live on this endpoint.
  ///
  /// NOTE: this endpoint also returns the account password in plaintext.
  /// [UserModel] deliberately ignores that field so it never reaches storage.
  /*
  Future<UserModel> fetchProfile(int userId) async {
    final response = await _api.get('/Users/$userId');
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw Exception('Unexpected profile response from server.');
    }
    /*
    final user = UserModel.fromJson(data);
    await _storage.saveUserSession(user.toRawJson());
    return user;
    */
    // Gene - Nov, 28, 2026: Preserve canonical email from cached session / gateway login when /Users/{id} omits an email field.
    var user = UserModel.fromJson(data);
    if (user.email.trim().isEmpty) {
      String? fallbackEmail;
      final existingJson = await _storage.getUserSession();
      if (existingJson != null && existingJson.isNotEmpty) {
        try {
          fallbackEmail = UserModel.fromRawJson(existingJson).email.trim();
        } catch (_) {}
      }
      if (fallbackEmail == null || fallbackEmail.isEmpty) {
        fallbackEmail =
            (await _storage.read(AppConstants.keyPowerSyncUserId))?.trim();
      }
      if (fallbackEmail != null && fallbackEmail.isNotEmpty) {
        user = UserModel(
          id: user.id,
          username: user.username,
          fname: user.fname,
          lname: user.lname,
          email: fallbackEmail,
          accessLevelId: user.accessLevelId,
          active: user.active,
          menus: user.menus,
          contactNumber: user.contactNumber,
          address: user.address,
        );
      }
    }
    await _storage.saveUserSession(user.toRawJson());
    return user;
  }
  */
  // Gene - Dec, 6, 2026: allow caller to gate session persistence and keep fallback email scoped to matching userId
  Future<UserModel> fetchProfile(
    int userId, {
    bool persistSession = true,
  }) async {
    /*
    final response = await _api.get('/Users/$userId');
    */
    // Gene - Dec, 20, 2026: keep current session if /Users/{id} returns 401 on SwitchReadApi
    final response = await _api.get(
      '/Users/$userId',
      options: Options(
        extra: const {ApiClient.suppressUnauthorizedOption: true},
      ),
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw Exception('Unexpected profile response from server.');
    }
    var user = UserModel.fromJson(data);
    /*
    if (user.email.trim().isEmpty) {
      String? fallbackEmail;
      UserModel? existingUser;
      final existingJson = await _storage.getUserSession();
      if (existingJson != null && existingJson.isNotEmpty) {
        try {
          existingUser = UserModel.fromRawJson(existingJson);
          if (existingUser.id == userId) {
            fallbackEmail = existingUser.email.trim();
          }
        } catch (_) {}
      }
      if ((fallbackEmail == null || fallbackEmail.isEmpty) &&
          (persistSession ||
              existingUser == null ||
              existingUser.id == userId)) {
        fallbackEmail =
            (await _storage.read(AppConstants.keyPowerSyncUserId))?.trim();
      }
      if (fallbackEmail != null && fallbackEmail.isNotEmpty) {
        user = UserModel(
          id: user.id,
          username: user.username,
          fname: user.fname,
          lname: user.lname,
          email: fallbackEmail,
          accessLevelId: user.accessLevelId,
          active: user.active,
          menus: user.menus,
          contactNumber: user.contactNumber,
          address: user.address,
        );
      }
    }
    */
    // Gene - Dec, 13, 2026: keep stored numericUserId, teams, and fallback email when GET /api/Users/{id} omits them
    UserModel? existingUser;
    final existingJson = await _storage.getUserSession();
    if (existingJson != null && existingJson.isNotEmpty) {
      try {
        existingUser = UserModel.fromRawJson(existingJson);
      } catch (_) {}
    }
    final sameUser = existingUser != null &&
        (existingUser.id == userId ||
            existingUser.effectiveNumericUserId == userId);
    String? resolvedEmail = user.email.trim();
    if (resolvedEmail.isEmpty) {
      if (sameUser) {
        resolvedEmail = existingUser.email.trim();
      }
      if (resolvedEmail.isEmpty &&
          (persistSession || existingUser == null || sameUser)) {
        resolvedEmail =
            (await _storage.read(AppConstants.keyPowerSyncUserId))?.trim() ??
                '';
      }
    }
    final storedNumeric = int.tryParse(
      (await _storage.read(AppConstants.keyPowerSyncNumericUserId))?.trim() ??
          '',
    );
    final resolvedNumericId = user.numericUserId ??
        (sameUser ? existingUser.numericUserId : null) ??
        ((storedNumeric != null && storedNumeric > 0) ? storedNumeric : null) ??
        (user.id > 0 ? user.id : (userId > 0 ? userId : null));
    final resolvedTeams = user.teams.isNotEmpty
        ? user.teams
        : (sameUser ? existingUser.teams : const <UserTeamSummary>[]);
    user = user.copyWith(
      email: resolvedEmail.isNotEmpty ? resolvedEmail : user.email,
      numericUserId: resolvedNumericId,
      teams: resolvedTeams,
    );
    if (persistSession) {
      await _storage.saveUserSession(user.toRawJson());
    }
    return user;
  }

  /// Ask the server to email a reset link for [username].
  ///
  /// The endpoint keys off the account username, not the email address; it
  /// rejects an `email` field with a 400 and answers an unknown account with a
  /// 404. The reset link it sends carries a JWT that `/Auth/reset-password`
  /// consumes.
  Future<void> requestPasswordReset(String username) async {
    await _api.post(
      '/Auth/request-password-reset',
      data: {'username': username.trim()},
    );
  }

  /// Terminate session and clear secure storage
  Future<void> logout() async {
    await _storage.clearCredentials();
  }
}
