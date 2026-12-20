/*
import 'dart:async';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';

/// Central reactive signals for technician authentication state.
class AuthSignals {
  static final AuthSignals instance = AuthSignals._internal();
  factory AuthSignals() => instance;
  AuthSignals._internal();

  final AuthService _authService = AuthService();

  // Signals
  final currentUser = signal<UserModel?>(null);
  final authLoading = signal<bool>(false);
  final authError = signal<String?>(null);
  final rememberMe = signal<bool>(true);
  // Gene - Nov, 28, 2026: Non-destructive in-place re-authentication signals so expired tokens NEVER wipe ps_crud or pending_attachments.
  final reauthRequired = signal<bool>(false);
  final reauthReason = signal<String?>(null);
  // Gene - Nov, 28, 2026: Cooldown timestamp when POST /api/Auth/login returns 429 RATE_LIMITED.
  final rateLimitUntil = signal<DateTime?>(null);
  // Gene - Dec, 6, 2026: epoch counter so stale in-flight profile fetches ignore results after logout or account switch
  int _authEpoch = 0;

  // Computed state
  late final ReadonlySignal<bool> isAuthenticated = computed(
    () => currentUser.value != null,
  );

  /// Restore user session on startup
  Future<void> restoreSession() async {
    _authEpoch++;
    authLoading.value = true;
    try {
      final user = await _authService.restoreSession();
      currentUser.value = user;
      if (user != null && PowerSyncService.instance.isInitialized) {
        unawaited(PowerSyncService.instance.reconnect());
      }
    } catch (e) {
      authError.value = e.toString();
    } finally {
      authLoading.value = false;
    }
  }

  /// Perform technician login
  Future<bool> login({
    required String username,
    required String password,
  }) async {
    _authEpoch++;
    authLoading.value = true;
    authError.value = null;
    try {
      final user = await _authService.login(
        username: username,
        password: password,
      );
      currentUser.value = user;
      reauthRequired.value = false;
      reauthReason.value = null;
      rateLimitUntil.value = null;
      if (PowerSyncService.instance.isInitialized) {
        unawaited(PowerSyncService.instance.reconnect());
      }
      return true;
    } on RateLimitedAuthException catch (e) {
      rateLimitUntil.value =
          DateTime.now().add(Duration(seconds: e.retryAfterSeconds));
      authError.value =
          '${e.message} (Please wait ${e.retryAfterSeconds}s before retrying.)';
      return false;
    } catch (e) {
      authError.value = e.toString().replaceAll('Exception: ', '');
      return false;
    } finally {
      authLoading.value = false;
    }
  }

  // Gene - Nov, 28, 2026: Trigger in-place re-login on 401 without calling logout() or disconnectAndClear(), preserving local SQLite & ps_crud.
  void requireReauth({String? reason}) {
    if (currentUser.value == null) return;
    reauthReason.value = reason ??
        'Your sync session expired. Sign in again to resume uploading.';
    reauthRequired.value = true;
  }

  void clearReauthPrompt() {
    reauthRequired.value = false;
    reauthReason.value = null;
    rateLimitUntil.value = null;
  }

  // Gene - Dec, 13, 2026: apply refreshed numericUserId and teams into the live currentUser signal without disturbing session state
  void applyGatewaySessionMetadata({
    int? numericUserId,
    List<UserTeamSummary>? teams,
  }) {
    final current = currentUser.value;
    if (current == null) return;
    final nextNumeric =
        (numericUserId != null && numericUserId > 0)
            ? numericUserId
            : current.numericUserId;
    final nextTeams = teams ?? current.teams;
    currentUser.value = current.copyWith(
      numericUserId: nextNumeric,
      teams: nextTeams,
    );
  }

  Future<bool> reauthenticate({
    required String username,
    required String password,
  }) =>
      login(username: username, password: password);

  /// Refresh the signed-in technician's profile from the server.
  /// Silently keeps the cached profile when offline.
  Future<void> refreshProfile() async {
    final current = currentUser.value;
    if (current == null) return;
    try {
      final previousEmail = current.email.trim().toLowerCase();
      final updated = await _authService.fetchProfile(current.id);
      currentUser.value = updated;
      // Gene - Nov, 28, 2026: Only reconnect PowerSync on profile refresh if the email changed or sync is disconnected, avoiding needless stream restarts.
      final nextEmail = updated.email.trim().toLowerCase();
      if (PowerSyncService.instance.isInitialized &&
          (previousEmail != nextEmail ||
              !PowerSyncService.instance.isConnected)) {
        unawaited(PowerSyncService.instance.reconnect());
      }
    } catch (_) {
      // Offline or endpoint unavailable: the cached session stays valid.
    }
  }

  /// Perform technician logout
  // Gene - Nov, 28, 2026: Preserve optional reason banner message when 401 session expiry triggers automatic logout.
  Future<void> logout({String? reason}) async {
    await _authService.logout();
    currentUser.value = null;
    authError.value = reason;
    reauthRequired.value = false;
    reauthReason.value = null;
    rateLimitUntil.value = null;
    if (PowerSyncService.instance.isInitialized) {
      unawaited(PowerSyncService.instance.disconnectAndClear());
    }
  }
}
*/
// Gene - Dec, 5, 2026: wipe local DB synchronously on logout or account switch while keeping same-user reauth intact
import 'dart:async';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:signals_flutter/signals_flutter.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
// Gene - Dec, 8, 2026: import local PII caches so logout and account switch always clear them even if PowerSync isn't initialized
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/remote_photo_cache_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_tracking_service.dart';
// Gene - Dec, 19, 2026: clear inventory and staged BOM caches on logout or account switch
import 'package:swithfiber_tech_ps/features/inventory/signals/inventory_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
// Gene - Dec, 13, 2026: import UserTeamSummary to update active teams in memory after gateway refresh
import 'package:swithfiber_tech_ps/features/teams/models/team_models.dart';
import 'package:swithfiber_tech_ps/features/toolkit/services/bom_handoff_service.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';

/// Central reactive signals for technician authentication state.
class AuthSignals {
  static final AuthSignals instance = AuthSignals._internal();
  factory AuthSignals() => instance;
  AuthSignals._internal({
    AuthService? authService,
    SecureStorageService? storage,
    PowerSyncService? powerSync,
  })  : _authService = authService ?? AuthService(),
        _storage = storage ?? SecureStorageService.instance,
        _powerSync = powerSync ?? PowerSyncService.instance;

  @visibleForTesting
  factory AuthSignals.forTesting({
    AuthService? authService,
    SecureStorageService? storage,
    PowerSyncService? powerSync,
  }) =>
      AuthSignals._internal(
        authService: authService,
        storage: storage,
        powerSync: powerSync,
      );

  final AuthService _authService;
  final SecureStorageService _storage;
  final PowerSyncService _powerSync;

  // Signals
  final currentUser = signal<UserModel?>(null);
  final authLoading = signal<bool>(false);
  final authError = signal<String?>(null);
  final rememberMe = signal<bool>(true);
  // Gene - Nov, 28, 2026: Non-destructive in-place re-authentication signals so expired tokens NEVER wipe ps_crud or pending_attachments.
  final reauthRequired = signal<bool>(false);
  final reauthReason = signal<String?>(null);
  // Gene - Dec, 20, 2026: track dialog dismissal separately so the expired banner stays visible without re-popping
  final reauthPromptDismissed = signal<bool>(false);
  // Gene - Nov, 28, 2026: Cooldown timestamp when POST /api/Auth/login returns 429 RATE_LIMITED.
  final rateLimitUntil = signal<DateTime?>(null);
  // Gene - Dec, 6, 2026: epoch counter so stale in-flight profile fetches ignore results after logout or account switch
  int _authEpoch = 0;

  // Computed state
  late final ReadonlySignal<bool> isAuthenticated = computed(
    () => currentUser.value != null,
  );

  Future<String> _readLastSyncedEmail() async {
    try {
      return (await _storage.read(AppConstants.keyLastSyncedUserEmail))
              ?.trim()
              .toLowerCase() ??
          '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _writeLastSyncedEmail(String email) async {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return;
    try {
      await _storage.write(AppConstants.keyLastSyncedUserEmail, clean);
    } catch (_) {}
  }

  /// Restore user session on startup
  Future<void> restoreSession() async {
    _authEpoch++;
    authLoading.value = true;
    try {
      final user = await _authService.restoreSession();
      if (user == null) {
        /*
        if (_powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
        */
        /*
        // Gene - Dec, 8, 2026: clear local PII caches alongside PowerSync when no session is restored
        await _clearLocalPiiCaches();
        if (_powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
        */
        // Gene - Dec, 13, 2026: never wipe SQLite on restoreSession when offline mutations or attachments are still queued
        final pendingUploads = _powerSync.isInitialized
            ? await _powerSync.countPendingUploads()
            : 0;
        if (pendingUploads == 0) {
          await _clearLocalPiiCaches();
          if (_powerSync.isInitialized) {
            try {
              await _powerSync.disconnectAndClear(storage: _storage);
            } catch (_) {}
          }
        }
        currentUser.value = null;
        // Gene - Dec, 20, 2026: reset reauth flags when no cached session is restored
        reauthRequired.value = false;
        reauthPromptDismissed.value = false;
        return;
      }

      final nextEmail = user.email.trim().toLowerCase();
      final prevOwnerEmail = await _readLastSyncedEmail();
      /*
      if (prevOwnerEmail.isNotEmpty &&
          nextEmail.isNotEmpty &&
          prevOwnerEmail != nextEmail &&
          _powerSync.isInitialized) {
        try {
          await _powerSync.disconnectAndClear(storage: _storage);
        } catch (_) {}
      }
      */
      // Gene - Dec, 8, 2026: clear local PII caches alongside PowerSync when switching accounts on startup
      if (prevOwnerEmail.isNotEmpty &&
          nextEmail.isNotEmpty &&
          prevOwnerEmail != nextEmail) {
        await _clearLocalPiiCaches();
        if (_powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
      }
      await _writeLastSyncedEmail(nextEmail);
      currentUser.value = user;
      /*
      if (_powerSync.isInitialized) {
        unawaited(_powerSync.reconnect());
      }
      */
      // Gene - Dec, 13, 2026: open reauth prompt instead of reconnecting when an earlier 401 cleared tokens
      if (await _authService.hasReauthPending()) {
        reauthReason.value =
            'Your session expired. Sign in again to resume syncing.';
        // Gene - Dec, 20, 2026: allow the dialog to open once on startup when reauth is pending
        reauthPromptDismissed.value = false;
        reauthRequired.value = true;
      } else if (_powerSync.isInitialized) {
        unawaited(_powerSync.reconnect());
      }
    } catch (e) {
      authError.value = e.toString();
    } finally {
      authLoading.value = false;
    }
  }

  /// Perform technician login
  Future<bool> login({
    required String username,
    required String password,
  }) async {
    _authEpoch++;
    authLoading.value = true;
    authError.value = null;
    try {
      final prevInMemoryEmail =
          currentUser.value?.email.trim().toLowerCase() ?? '';
      final prevOwnerEmail = await _readLastSyncedEmail();

      final user = await _authService.login(
        username: username,
        password: password,
      );

      final nextEmail = user.email.trim().toLowerCase();
      final isSameUser = nextEmail.isNotEmpty &&
          ((prevInMemoryEmail.isNotEmpty && prevInMemoryEmail == nextEmail) ||
              (prevInMemoryEmail.isEmpty &&
                  prevOwnerEmail.isNotEmpty &&
                  prevOwnerEmail == nextEmail));
      /*
      if (!isSameUser && _powerSync.isInitialized) {
        try {
          await _powerSync.disconnectAndClear(storage: _storage);
        } catch (_) {}
      }
      */
      if (!isSameUser) {
        await _clearLocalPiiCaches();
        if (_powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
      }
      await _writeLastSyncedEmail(nextEmail);

      currentUser.value = user;
      reauthRequired.value = false;
      reauthReason.value = null;
      // Gene - Dec, 20, 2026: reset dismissal flag after a fresh sign-in
      reauthPromptDismissed.value = false;
      rateLimitUntil.value = null;
      if (_powerSync.isInitialized) {
        unawaited(_powerSync.reconnect());
      }
      return true;
    } on RateLimitedAuthException catch (e) {
      rateLimitUntil.value =
          DateTime.now().add(Duration(seconds: e.retryAfterSeconds));
      authError.value =
          '${e.message} (Please wait ${e.retryAfterSeconds}s before retrying.)';
      return false;
    } catch (e) {
      authError.value = e.toString().replaceAll('Exception: ', '');
      return false;
    } finally {
      authLoading.value = false;
    }
  }

  /*
  // Gene - Nov, 28, 2026: Trigger in-place re-login on 401 without calling logout() or disconnectAndClear(), preserving local SQLite & ps_crud.
  void requireReauth({String? reason}) {
    if (currentUser.value == null) return;
    reauthReason.value = reason ??
        'Your sync session expired. Sign in again to resume uploading.';
    reauthRequired.value = true;
  }

  void clearReauthPrompt() {
    reauthRequired.value = false;
    reauthReason.value = null;
    rateLimitUntil.value = null;
  }
  */
  // Gene - Dec, 20, 2026: ignore 401 prompts during login and keep dismissed modals closed across repeated errors
  void requireReauth({String? reason}) {
    if (currentUser.value == null || authLoading.value) return;
    reauthReason.value = reason ??
        'Your sync session expired. Sign in again to resume uploading.';
    if (!reauthRequired.value) {
      reauthPromptDismissed.value = false;
      reauthRequired.value = true;
    }
  }

  void dismissReauthDialog() {
    reauthPromptDismissed.value = true;
  }

  void clearReauthPrompt() {
    reauthRequired.value = false;
    reauthReason.value = null;
    reauthPromptDismissed.value = false;
    rateLimitUntil.value = null;
  }

  // Gene - Dec, 13, 2026: apply refreshed numericUserId and teams into the live currentUser signal without disturbing session state
  void applyGatewaySessionMetadata({
    int? numericUserId,
    List<UserTeamSummary>? teams,
  }) {
    final current = currentUser.value;
    if (current == null) return;
    final nextNumeric =
        (numericUserId != null && numericUserId > 0)
            ? numericUserId
            : current.numericUserId;
    final nextTeams = teams ?? current.teams;
    currentUser.value = current.copyWith(
      numericUserId: nextNumeric,
      teams: nextTeams,
    );
  }

  Future<bool> reauthenticate({
    required String username,
    required String password,
  }) =>
      login(username: username, password: password);

  /// Refresh the signed-in technician's profile from the server.
  /// Silently keeps the cached profile when offline.
  /*
  Future<void> refreshProfile() async {
    final current = currentUser.value;
    if (current == null) return;
    try {
      final previousEmail = current.email.trim().toLowerCase();
      final updated = await _authService.fetchProfile(current.id);
      final nextEmail = updated.email.trim().toLowerCase();
      if (nextEmail.isNotEmpty && previousEmail != nextEmail) {
        final prevOwnerEmail = await _readLastSyncedEmail();
        if (prevOwnerEmail.isNotEmpty &&
            prevOwnerEmail != nextEmail &&
            _powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
        await _writeLastSyncedEmail(nextEmail);
      }
      currentUser.value = updated;
      if (_powerSync.isInitialized) {
        if (previousEmail != nextEmail) {
          unawaited(_powerSync.reconnect());
        } else if (!_powerSync.isConnected) {
          unawaited(_powerSync.connectIfConfigured());
        }
      }
    } catch (_) {
      // Offline or endpoint unavailable: the cached session stays valid.
    }
  }
  */
  // Gene - Dec, 6, 2026: drop stale profile responses if the user logged out or switched accounts mid-request
  Future<void> refreshProfile() async {
    final current = currentUser.value;
    if (current == null) return;
    final epoch = _authEpoch;
    final targetId = current.id;
    try {
      final previousEmail = current.email.trim().toLowerCase();
      var updated = await _authService.fetchProfile(
        current.id,
        persistSession: false,
      );
      if (epoch != _authEpoch || currentUser.value?.id != targetId) return;

      /*
      if (updated.email.trim().isEmpty && previousEmail.isNotEmpty) {
        updated = UserModel(
          id: updated.id,
          username: updated.username,
          fname: updated.fname,
          lname: updated.lname,
          email: current.email.trim(),
          accessLevelId: updated.accessLevelId,
          active: updated.active,
          menus: updated.menus,
          contactNumber: updated.contactNumber,
          address: updated.address,
        );
      }
      */
      // Gene - Dec, 13, 2026: preserve email, numericUserId, and teams across /Users/{id} profile refreshes
      final preservedEmail = updated.email.trim().isNotEmpty
          ? updated.email.trim()
          : (previousEmail.isNotEmpty ? current.email.trim() : '');
      updated = updated.copyWith(
        email: preservedEmail,
        numericUserId: updated.numericUserId ?? current.numericUserId,
        teams: updated.teams.isNotEmpty ? updated.teams : current.teams,
      );

      await _storage.saveUserSession(updated.toRawJson());
      if (epoch != _authEpoch || currentUser.value?.id != targetId) return;

      final nextEmail = updated.email.trim().toLowerCase();
      if (nextEmail.isNotEmpty && previousEmail != nextEmail) {
        final prevOwnerEmail = await _readLastSyncedEmail();
        if (epoch != _authEpoch || currentUser.value?.id != targetId) return;
        /*
        if (prevOwnerEmail.isNotEmpty &&
            prevOwnerEmail != nextEmail &&
            _powerSync.isInitialized) {
          try {
            await _powerSync.disconnectAndClear(storage: _storage);
          } catch (_) {}
        }
        */
        // Gene - Dec, 8, 2026: clear local PII caches alongside PowerSync when profile refresh detects another account
        if (prevOwnerEmail.isNotEmpty && prevOwnerEmail != nextEmail) {
          await _clearLocalPiiCaches();
          if (_powerSync.isInitialized) {
            try {
              await _powerSync.disconnectAndClear(storage: _storage);
            } catch (_) {}
          }
        }
        if (epoch != _authEpoch || currentUser.value?.id != targetId) return;
        await _writeLastSyncedEmail(nextEmail);
      }
      if (epoch != _authEpoch || currentUser.value?.id != targetId) return;
      currentUser.value = updated;
      if (_powerSync.isInitialized) {
        if (previousEmail != nextEmail) {
          unawaited(_powerSync.reconnect());
        } else if (!_powerSync.isConnected) {
          unawaited(_powerSync.connectIfConfigured());
        }
      }
    } catch (_) {
      // Offline or endpoint unavailable: the cached session stays valid.
    }
  }

  // Gene - Dec, 8, 2026: clear static subscriber maps, drafts, and cached site/proof photos on sign-out or account switch
  Future<void> _clearLocalPiiCaches() async {
    JobOrderDto.clearMemoryCaches();
    // Gene - Dec, 19, 2026: clear team van stock signals and staged BOM when switching or signing out
    InventorySignals.instance.resetForAccountChange();
    BomHandoffService.instance.clear();
    try {
      await DraftStorageService.instance.clearAllDrafts();
    } catch (_) {}
    try {
      await RemotePhotoCacheService.instance.invalidateAll();
    } catch (_) {}
    try {
      await PhotoStorageService.instance.clearLocalPhotos();
    } catch (_) {}
  }

  /// Perform technician logout
  // Gene - Nov, 28, 2026: Preserve optional reason banner message when 401 session expiry triggers automatic logout.
  /*
  Future<void> logout({String? reason}) async {
    _authEpoch++;
    await _authService.logout();
    // Gene - Dec, 8, 2026: wipe cached subscriber PII even if PowerSync was not initialized
    await _clearLocalPiiCaches();
    if (_powerSync.isInitialized) {
      try {
        await _powerSync.disconnectAndClear(storage: _storage);
      } catch (_) {}
    }
    currentUser.value = null;
    authError.value = reason;
    reauthRequired.value = false;
    reauthReason.value = null;
    rateLimitUntil.value = null;
  }
  */
  // Gene - Dec, 13, 2026: refuse logout and never disconnectAndClear while ps_crud or pending_attachments has unsynced data
  Future<bool> logout({String? reason, bool force = false}) async {
    if (!force && _powerSync.isInitialized) {
      /*
      final pendingUploads = await _powerSync.disconnectAndClearIfClean(
        storage: _storage,
      );
      if (pendingUploads > 0) {
        authError.value =
            'Cannot sign out while $pendingUploads offline item(s) are waiting to sync.';
        return false;
      }
      await GpsTrackingService.instance.stopForLogout();
      _authEpoch++;
      await _authService.logout();
      await _clearLocalPiiCaches();
      */
      /*
      // Gene - Dec, 19, 2026: check pending count first so the OFF_DUTY pin uploads before tokens are cleared
      final pendingBeforeStop = await _powerSync.countPendingUploads();
      if (pendingBeforeStop > 0) {
        authError.value =
            'Cannot sign out while $pendingBeforeStop offline item(s) are waiting to sync.';
        return false;
      }
      await GpsTrackingService.instance.stopForLogout();
      final pendingUploads = await _powerSync.disconnectAndClearIfClean(
        storage: _storage,
      );
      if (pendingUploads > 0) {
        authError.value =
            'Cannot sign out while $pendingUploads offline item(s) are waiting to sync.';
        return false;
      }
      _authEpoch++;
      await _authService.logout();
      await _clearLocalPiiCaches();
      */
      // Gene - Dec, 19, 2026: keep disconnectAndClearIfClean as one root-zone step; auth tokens are cleared later in _authService.logout()
      final pendingUploads = await _powerSync.disconnectAndClearIfClean(
        storage: _storage,
      );
      if (pendingUploads > 0) {
        authError.value =
            'Cannot sign out while $pendingUploads offline item(s) are waiting to sync.';
        return false;
      }
      await GpsTrackingService.instance.stopForLogout();
      _authEpoch++;
      await _authService.logout();
      await _clearLocalPiiCaches();
    } else {
      await GpsTrackingService.instance.stopForLogout();
      _authEpoch++;
      await _authService.logout();
      await _clearLocalPiiCaches();
      if (_powerSync.isInitialized) {
        try {
          await _powerSync.disconnectAndClear(storage: _storage);
        } catch (_) {}
      }
    }
    currentUser.value = null;
    authError.value = reason;
    reauthRequired.value = false;
    reauthReason.value = null;
    // Gene - Dec, 20, 2026: clear dismissal flag on logout
    reauthPromptDismissed.value = false;
    rateLimitUntil.value = null;
    return true;
  }
}
