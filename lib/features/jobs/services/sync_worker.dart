import 'dart:convert';
// Gene - Nov, 30, 2026: Added dart:typed_data and job_order_images_model imports for hydrating untouched server images before PUT /api/JobOrders/{id}.
import 'dart:typed_data';

import 'package:signals_flutter/signals_flutter.dart';
import '../../../core/database/daos/job_orders_dao.dart';
import '../../../core/database/daos/sync_error_logs_dao.dart';
import '../../../core/network/network_exceptions.dart';
import '../../../core/network/request_snapshot.dart';
import '../models/job_order_images_model.dart';
import '../models/job_order_model.dart';
import 'job_orders_api.dart';

/// Background worker that synchronizes offline-edited jobs with the backend API.
class SyncWorker {
  final JobOrdersDao _dao;
  final JobOrdersApi _api;

  /// Where refused pushes are recorded. Optional so tests that only care
  /// about sync behaviour can leave it out.
  final SyncErrorLogsDao? _errorLog;
  // Gene - Nov, 30, 2026: Added optional onJobSynced callback to invalidate memory/disk photo caches after upload, matching ServiceOrdersSyncWorker.
  final void Function(int jobId)? _onJobSynced;

  /*
  SyncWorker(this._dao, {JobOrdersApi? api, SyncErrorLogsDao? errorLog})
      : _api = api ?? DioJobOrdersApi(),
        _errorLog = errorLog;
  */
  SyncWorker(
    this._dao, {
    JobOrdersApi? api,
    SyncErrorLogsDao? errorLog,
    void Function(int jobId)? onJobSynced,
  })  : _api = api ?? DioJobOrdersApi(),
        _errorLog = errorLog,
        _onJobSynced = onJobSynced;

  // Reactive state
  final isSyncing = signal<bool>(false);
  final pendingCount = signal<int>(0);
  final lastSyncTime = signal<DateTime?>(null);
  final syncError = signal<String?>(null);
  // Gene - Nov, 30, 2026: Coalesce overlapping syncPendingJobs calls into a re-run loop so back-to-back report save + job completion never drop edits.
  Future<SyncResult>? _activeSync;
  bool _rerunRequested = false;

  /// Refresh pending count from the local database
  Future<int> refreshPendingCount() async {
    final count = await _dao.countUnsynced();
    pendingCount.value = count;
    return count;
  }

  /// Run sync process for all pending unsynced records
  /*
  Future<SyncResult> syncPendingJobs() async {
    if (isSyncing.value) {
      return SyncResult(success: false, message: 'Sync already in progress');
    }

    isSyncing.value = true;
    syncError.value = null;

    int syncedSuccess = 0;
    int syncedFailed = 0;
    int removed = 0;
    // One line per job the server refused, carrying the status code and the
    // server's own message.
    final failures = <String>[];

    try {
      final unsynced = await _dao.getUnsyncedJobs();
      pendingCount.value = unsynced.length;

      if (unsynced.isEmpty) {
        lastSyncTime.value = DateTime.now();
        return SyncResult(
            success: true, syncedCount: 0, message: 'All jobs are up to date.');
      }

      // Gene - Nov, 23, 2026: Extracted _pushJob helper so syncPendingJobs and syncSingleJob share the exact push/error-logging path.
      for (final dto in unsynced) {
        final outcome = await _pushJob(dto, failures: failures);
        switch (outcome) {
          case _JobPushOutcome.synced:
            syncedSuccess++;
          case _JobPushOutcome.removed:
            removed++;
          case _JobPushOutcome.failed:
            syncedFailed++;
        }
      }

      final remaining = await _dao.countUnsynced();
      pendingCount.value = remaining;
      lastSyncTime.value = DateTime.now();

      final parts = <String>[
        if (syncedSuccess > 0) 'Synced $syncedSuccess job order(s).',
        if (removed > 0)
          '$removed job order(s) no longer exist on the server and were removed.',
        if (syncedFailed > 0) '$syncedFailed remaining offline.',
      ];

      syncError.value = failures.isEmpty ? null : failures.join('\n');

      return SyncResult(
        success: syncedFailed == 0,
        syncedCount: syncedSuccess,
        failedCount: syncedFailed,
        removedCount: removed,
        message: parts.join(' '),
        failures: List.unmodifiable(failures),
      );
    } catch (e) {
      syncError.value = e.toString();
      return SyncResult(success: false, message: 'Sync failed: $e');
    } finally {
      isSyncing.value = false;
    }
  }
  */
  Future<SyncResult> syncPendingJobs() {
    final active = _activeSync;
    if (active != null) {
      _rerunRequested = true;
      return active;
    }
    final future = _runSyncPendingJobs();
    _activeSync = future;
    return future;
  }

  Future<SyncResult> _runSyncPendingJobs() async {
    isSyncing.value = true;
    syncError.value = null;

    int totalSynced = 0;
    int totalRemoved = 0;
    int lastFailed = 0;
    List<String> lastFailures = const [];

    try {
      do {
        _rerunRequested = false;
        int passSynced = 0;
        int passFailed = 0;
        int passRemoved = 0;
        final passFailures = <String>[];

        final unsynced = await _dao.getUnsyncedJobs();
        pendingCount.value = unsynced.length;

        if (unsynced.isEmpty) {
          lastFailed = 0;
          lastFailures = const [];
          continue;
        }

        for (final dto in unsynced) {
          final outcome = await _pushJob(dto, failures: passFailures);
          switch (outcome) {
            case _JobPushOutcome.synced:
              passSynced++;
            case _JobPushOutcome.removed:
              passRemoved++;
            case _JobPushOutcome.failed:
              passFailed++;
          }
        }

        totalSynced += passSynced;
        totalRemoved += passRemoved;
        lastFailed = passFailed;
        lastFailures = passFailures;
      } while (_rerunRequested);

      final remaining = await _dao.countUnsynced();
      pendingCount.value = remaining;
      lastSyncTime.value = DateTime.now();

      if (totalSynced == 0 && totalRemoved == 0 && lastFailed == 0) {
        syncError.value = null;
        return SyncResult(
          success: true,
          syncedCount: 0,
          message: 'All jobs are up to date.',
        );
      }

      final parts = <String>[
        if (totalSynced > 0) 'Synced $totalSynced job order(s).',
        if (totalRemoved > 0)
          '$totalRemoved job order(s) no longer exist on the server and were removed.',
        if (lastFailed > 0) '$lastFailed remaining offline.',
      ];

      syncError.value = lastFailures.isEmpty ? null : lastFailures.join('\n');

      return SyncResult(
        success: lastFailed == 0,
        syncedCount: totalSynced,
        failedCount: lastFailed,
        removedCount: totalRemoved,
        message: parts.join(' '),
        failures: List.unmodifiable(lastFailures),
      );
    } catch (e) {
      syncError.value = e.toString();
      return SyncResult(success: false, message: 'Sync failed: $e');
    } finally {
      isSyncing.value = false;
      _activeSync = null;
      _rerunRequested = false;
    }
  }

  // Gene - Nov, 23, 2026: Sync a single unsynced job order by ID for SyncErrorLogScreen per-item Retry.
  Future<bool> syncSingleJob(int jobId) async {
    if (isSyncing.value) return false;
    isSyncing.value = true;
    syncError.value = null;
    try {
      final dto = await _dao.getJobById(jobId);
      if (dto == null) {
        await refreshPendingCount();
        return false;
      }
      final failures = <String>[];
      final outcome = await _pushJob(dto, failures: failures);
      await refreshPendingCount();
      lastSyncTime.value = DateTime.now();
      if (failures.isNotEmpty) {
        syncError.value = failures.join('\n');
      }
      return outcome == _JobPushOutcome.synced ||
          outcome == _JobPushOutcome.removed;
    } catch (e) {
      syncError.value = e.toString();
      return false;
    } finally {
      isSyncing.value = false;
    }
  }

  // Gene - Nov, 30, 2026: Fetch and hydrate existing remote server photos from GetJobOrderImage so subsequent PUTs re-attach their IFormFile parts and never wipe previously uploaded images.
  Future<Map<String, ({Uint8List bytes, String filename})>>
      _hydrateExistingServerImages(JobOrderDto dto) async {
    final remoteSlots = <String, String>{};
    final candidates = <String, String?>{
      'setupImage': dto.setupImage,
      'routerReadingImage': dto.routerReadingImage,
      'signedContractImage': dto.signedContractImage,
      'boxReadingImage': dto.boxReadingImage,
      'clientSignature': dto.clientSignature,
      'houseFront': dto.houseFront,
      'portLabelImage': dto.portLabelImage,
      // Gene - Dec, 15, 2026: re-hydrate speedtestImage before follow-up JO multipart PUTs
      'speedtestImage': dto.speedtestImage,
    };
    candidates.forEach((slot, value) {
      if (JobOrderDto.isRemoteServerImageRef(value)) {
        remoteSlots[slot] = value!.trim();
      }
    });
    if (remoteSlots.isEmpty) return const {};

    Map<String, dynamic>? raw;
    try {
      raw = await _api.fetchImages(dto.id);
    } catch (_) {
      return const {};
    }
    if (raw == null) return const {};

    final images = JobOrderImagesDto.fromJson(raw);
    final fileMap = <String, JobOrderImageFileDto?>{
      'setupImage': images.setupImage,
      'routerReadingImage': images.routerReadingImage,
      'signedContractImage': images.signedContractImage,
      'boxReadingImage': images.boxReadingImage,
      'clientSignature': images.clientSignature,
      'houseFront': images.houseFront,
      'portLabelImage': images.portLabelImage,
      'speedtestImage': images.speedtestImage,
    };

    final hydrated = <String, ({Uint8List bytes, String filename})>{};
    for (final slot in remoteSlots.keys) {
      final file = fileMap[slot];
      final bytes = file?.bytes;
      if (bytes == null || bytes.isEmpty) continue;
      final isPng = (file?.contentType?.toLowerCase().contains('png') ?? false) ||
          (file?.fileDownloadName?.toLowerCase().endsWith('.png') ?? false) ||
          slot == 'clientSignature';
      final ext = isPng ? 'png' : 'jpg';
      hydrated[slot] = (
        bytes: bytes,
        filename: '${slot.toLowerCase()}.$ext',
      );
    }
    return hydrated;
  }

  Future<_JobPushOutcome> _pushJob(
    JobOrderDto dto, {
    required List<String> failures,
  }) async {
    var payloadBytes = 0;
    Map<String, dynamic>? body;
    try {
      /*
      if (dto.hasCapturedPhotos) {
        final formData = await dto.toMultipartFormData();
        payloadBytes = formData.length;
        await _api.updateMultipart(dto.id, formData);
      } else {
        body = await dto.toApiJsonAsync();
        payloadBytes = utf8.encode(json.encode(body)).length;
        await _api.update(dto.id, body);
      }
      */
      // Gene - Nov, 30, 2026: Hydrate existing server photos before PUT /api/JobOrders/{id} so follow-up status/detail PUTs re-attach existing IFormFiles and never wipe server images.
      final existingServerImages = await _hydrateExistingServerImages(dto);
      if (dto.hasCapturedPhotos || existingServerImages.isNotEmpty) {
        final formData = await dto.toMultipartFormData(
          existingServerImages: existingServerImages,
        );
        payloadBytes = formData.length;
        await _api.updateMultipart(dto.id, formData);
      } else {
        body = await dto.toApiJsonAsync();
        payloadBytes = utf8.encode(json.encode(body)).length;
        await _api.update(dto.id, body);
      }
      /*
      await _replaceWithServerCopy(dto.id);
      */
      // Gene - Nov, 30, 2026: Pass pushedDto so _replaceWithServerCopy skips overwriting newer in-flight local edits and notifies onJobSynced.
      await _replaceWithServerCopy(dto);
      await _errorLog?.markResolved('JOB_ORDER', dto.id);
      return _JobPushOutcome.synced;
    } on ApiException catch (err) {
      if (err.statusCode == 404) {
        await _dao.deleteJob(dto.id);
        await _errorLog?.markResolved('JOB_ORDER', dto.id);
        return _JobPushOutcome.removed;
      }
      failures.add('${dto.displayTicketNumber}: '
          'HTTP ${err.statusCode ?? "?"} ${err.message}');
      await _record(dto, err.statusCode, err.message, payloadBytes,
          body: body,
          method: err.requestMethod,
          url: err.requestUrl,
          response: err.details);
      return _JobPushOutcome.failed;
    } catch (e) {
      failures.add('${dto.displayTicketNumber}: $e');
      await _record(dto, null, e.toString(), payloadBytes, body: body);
      return _JobPushOutcome.failed;
    }
  }

  /// Writes one refused push to the on-phone log. Never lets a logging
  /// problem break the sync it is reporting on.
  ///
  /// The request is stored alongside so the log entry is something the
  /// backend team can replay, not just a status code. [method] and [url]
  /// fall back to the documented endpoint when the failure happened before
  /// Dio built the request.
  Future<void> _record(
      JobOrderDto dto, int? statusCode, String message, int payloadBytes,
      {Map<String, dynamic>? body,
      String? method,
      String? url,
      dynamic response}) async {
    try {
      await _errorLog?.log(
        entityType: 'JOB_ORDER',
        entityId: dto.id,
        reference: dto.displayTicketNumber,
        operation: dto.status.toLowerCase(),
        statusCode: statusCode,
        message: message,
        payloadBytes: payloadBytes,
        requestMethod: method ?? 'PUT',
        requestUrl: url ?? '/api/JobOrders/${dto.id}',
        requestBody: body == null ? null : RequestSnapshot.body(body),
        responseBody: RequestSnapshot.response(response),
      );
    } catch (_) {}
  }

  /// After the server accepted an edit, swap the local row for the server's
  /// own copy (its modified date, anything the office changed meanwhile) so
  /// the cache holds what actually exists. If that read fails the row is
  /// simply marked synced and the next full pull replaces it.
  /*
  Future<void> _replaceWithServerCopy(int id) async {
    try {
      final fresh = await _api.fetchById(id);
      if (fresh != null) {
        final existing = await _dao.getJobById(id);
        final freshDto = JobOrderDto.fromJson(fresh);
        final toSave = existing != null
            ? existing.mergeWithServer(freshDto, freshJson: fresh)
            : freshDto;
        await _dao.insertOrUpdateJob(toSave, synced: true);
        return;
      }
    } catch (_) {
      // Fall through: the update itself succeeded.
    }
    await _dao.markAsSynced(id);
  }
  */
  // Gene - Nov, 30, 2026: Extract _hasNewerLocalEdit helper and guard before GET, after GET, and before fallback markAsSynced so in-flight local edits are never clobbered.
  bool _hasNewerLocalEdit(JobOrderDto? latest, JobOrderDto pushedDto) {
    return latest != null &&
        !latest.isSynced &&
        (latest.status != pushedDto.status ||
            latest.onsiteStatus != pushedDto.onsiteStatus ||
            latest.onsiteRemarks != pushedDto.onsiteRemarks ||
            latest.statusRemarks != pushedDto.statusRemarks ||
            latest.clientSignature != pushedDto.clientSignature ||
            latest.setupImage != pushedDto.setupImage ||
            latest.boxReadingImage != pushedDto.boxReadingImage ||
            latest.routerReadingImage != pushedDto.routerReadingImage ||
            latest.signedContractImage != pushedDto.signedContractImage ||
            latest.houseFront != pushedDto.houseFront ||
            latest.portLabelImage != pushedDto.portLabelImage ||
            latest.speedtestImage != pushedDto.speedtestImage ||
            latest.startTimeStamp != pushedDto.startTimeStamp ||
            latest.endTimeStamp != pushedDto.endTimeStamp ||
            (latest.updatedAt != null &&
                pushedDto.updatedAt != null &&
                latest.updatedAt!.isAfter(pushedDto.updatedAt!)));
  }

  // Gene - Nov, 30, 2026: Guard post-push server replacement against overwriting newer local edits made while the HTTP request was in flight, and trigger photo cache invalidation.
  Future<void> _replaceWithServerCopy(JobOrderDto pushedDto) async {
    final latest = await _dao.getJobById(pushedDto.id);
    /*
    final hasNewerLocalEdit = latest != null &&
        !latest.isSynced &&
        (latest.status != pushedDto.status ||
            latest.onsiteStatus != pushedDto.onsiteStatus ||
            latest.onsiteRemarks != pushedDto.onsiteRemarks ||
            latest.statusRemarks != pushedDto.statusRemarks ||
            latest.clientSignature != pushedDto.clientSignature ||
            latest.setupImage != pushedDto.setupImage ||
            latest.boxReadingImage != pushedDto.boxReadingImage ||
            latest.routerReadingImage != pushedDto.routerReadingImage ||
            latest.signedContractImage != pushedDto.signedContractImage ||
            latest.houseFront != pushedDto.houseFront ||
            latest.portLabelImage != pushedDto.portLabelImage ||
            latest.speedtestImage != pushedDto.speedtestImage ||
            latest.startTimeStamp != pushedDto.startTimeStamp ||
            latest.endTimeStamp != pushedDto.endTimeStamp ||
            (latest.updatedAt != null &&
                pushedDto.updatedAt != null &&
                latest.updatedAt!.isAfter(pushedDto.updatedAt!)));
    if (hasNewerLocalEdit) {
    */
    if (_hasNewerLocalEdit(latest, pushedDto)) {
      _rerunRequested = true;
      return;
    }

    try {
      final fresh = await _api.fetchById(pushedDto.id);
      if (fresh != null) {
        final existing = await _dao.getJobById(pushedDto.id);
        /*
        if (existing != null &&
            !existing.isSynced &&
            existing.status != pushedDto.status) {
        */
        if (_hasNewerLocalEdit(existing, pushedDto)) {
          _rerunRequested = true;
          return;
        }
        final freshDto = JobOrderDto.fromJson(fresh);
        /*
        final toSave = existing != null
            ? existing.mergeWithServer(freshDto, freshJson: fresh)
            : freshDto;
        await _dao.insertOrUpdateJob(toSave, synced: true);
        */
        // Gene - Nov, 30, 2026: Offload any inline data URLs retained across mergeWithServer to local photo files so SQLite never stores raw base64 images.
        final merged = existing != null
            ? existing.mergeWithServer(freshDto, freshJson: fresh)
            : freshDto;
        final toSave = await merged.withOffloadedPhotos();
        await _dao.insertOrUpdateJob(toSave, synced: true);
        _onJobSynced?.call(pushedDto.id);
        return;
      }
    } catch (_) {
      // Fall through: the update itself succeeded.
    }
    final fallbackCurrent = await _dao.getJobById(pushedDto.id);
    if (_hasNewerLocalEdit(fallbackCurrent, pushedDto)) {
      _rerunRequested = true;
      return;
    }
    await _dao.markAsSynced(pushedDto.id);
    _onJobSynced?.call(pushedDto.id);
  }
}

class SyncResult {
  final bool success;
  final int syncedCount;
  final int failedCount;

  /// Pending edits whose job the server no longer has; dropped locally.
  final int removedCount;
  final String message;

  /// One line per refused job: its ticket, the HTTP status and what the
  /// server said. Empty when nothing failed.
  final List<String> failures;

  SyncResult({
    required this.success,
    this.syncedCount = 0,
    this.failedCount = 0,
    this.removedCount = 0,
    required this.message,
    this.failures = const [],
  });
}

enum _JobPushOutcome { synced, removed, failed }
