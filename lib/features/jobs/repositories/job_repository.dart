import 'dart:async';
// Gene - Nov, 28, 2026: Added convert/io, sqlite_async, PendingAttachmentsDao, and RemotePhotoCacheService for PowerSync v12 disk-backed photos.
import 'dart:convert';
import 'dart:io';
import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;
import '../../../core/database/app_database.dart';
import '../../../core/database/daos/job_orders_dao.dart';
import '../../../core/database/daos/pending_attachments_dao.dart';
import '../../../core/database/daos/sync_error_logs_dao.dart';
import '../../../core/network/network_exceptions.dart';
// Gene - Nov, 26, 2026: Added WorkTimingHistoryDao and WorkTimingEntry imports for recording restartable Job Order timing sessions.
import '../../../core/database/daos/work_timing_history_dao.dart';
import '../../../core/database/models/pending_attachment.dart';
/*
import '../../../core/database/models/work_timing_entry.dart';
*/
// Gene - Dec, 13, 2026: import WorkClock v2 models and repository for work_clock_sessions timing
import '../../../core/database/models/work_clock_session.dart';
import '../../work_clocks/repositories/work_clock_repository.dart';
// Gene - Dec, 8, 2026: import DraftStorageService to clear report drafts on completion or reschedule
import '../../../core/services/draft_storage_service.dart';
import '../../../core/services/photo_storage_service.dart';
import '../../../core/services/remote_photo_cache_service.dart';
// Gene - Dec, 18, 2026: clear cached Application photos on full JO image cache clear
import '../../../core/services/application_photo_service.dart';
// Gene - Nov, 27, 2026: Added PowerSyncService import to detect replicated PowerSync mode.
import '../../../core/sync/powersync_service.dart';
/*
// Gene - Nov, 25, 2026: Added shared timing helpers for Job Order Start/Finish tracking.
import '../../../core/widgets/work_timing_bar.dart';
*/
// Gene - Dec, 13, 2026: import AuthSignals to stamp signed-in email into modified_by
import '../../auth/signals/auth_signals.dart';
import '../models/job_order_images_model.dart';
import '../models/job_order_model.dart';
import '../services/job_orders_api.dart';
import '../services/sync_worker.dart';

/// Repository coordinating the local PowerSync cache and remote API operations.
class JobRepository {
  final JobOrdersDao _dao;
  final JobOrdersApi _api;
  late final SyncWorker syncWorker;

  AppDatabase get database => _dao.database;

  /// The on-phone record of refused pushes, so the Settings screen can show
  /// it without reaching for a database singleton that does not exist.
  final SyncErrorLogsDao? errorLog;

  // Gene - Nov, 26, 2026: Optional WorkTimingHistoryDao to log every Start / Start Again / Finish session by userId and date.
  final WorkTimingHistoryDao? timingHistory;
  // Gene - Nov, 27, 2026: Flag callback indicating live PowerSync replication is active (skip legacy REST pull/push).
  final bool Function() _isReplicatedMode;

  /*
  JobRepository(this._dao, {JobOrdersApi? api, this.errorLog})
      : _api = api ?? DioJobOrdersApi() {
    syncWorker = SyncWorker(_dao, api: _api, errorLog: errorLog);
  }
  */
  final PendingAttachmentsDao? pendingAttachments;
  final Future<T> Function<T>(Future<T> Function(SqliteWriteContext tx))?
      runInTransaction;
  // Gene - Dec, 13, 2026: v15 WorkClockRepository managing work_clock_sessions for Job Orders
  late final WorkClockRepository workClocks;

  // Gene - Nov, 28, 2026: Accept optional PendingAttachmentsDao and write-transaction runner for atomic zero-Base64 photo queuing.
  JobRepository(
    this._dao, {
    JobOrdersApi? api,
    this.errorLog,
    this.timingHistory,
    this.pendingAttachments,
    this.runInTransaction,
    WorkClockRepository? workClocks,
    bool Function()? isReplicatedMode,
  })  : _api = api ?? DioJobOrdersApi(),
        _isReplicatedMode = isReplicatedMode ??
            (() => PowerSyncService.instance.isReplicatedMode) {
    this.workClocks = workClocks ??
        WorkClockRepository(
          _dao.database.workClockSessionsDao,
          isReplicatedMode: _isReplicatedMode,
        );
    /*
    syncWorker = SyncWorker(_dao, api: _api, errorLog: errorLog);
    */
    // Gene - Nov, 30, 2026: Invalidate memory and disk photo caches when SyncWorker completes a Job Order push.
    syncWorker = SyncWorker(
      _dao,
      api: _api,
      errorLog: errorLog,
      onJobSynced: clearImagesCache,
    );
  }

  // Gene - Nov 5, 2026: Cached Job Order site photo proofs and customer signature by job ID.
  final Map<int, JobOrderImagesDto> _imagesCache = {};
  // Gene - Nov, 28, 2026: Track 403 NOT_ASSIGNED job IDs to stop retries cleanly when reassigned on server.
  final Set<int> _notAssignedJobIds = <int>{};
  void Function(int jobId)? onJobNotAssigned;

  bool isJobNotAssigned(int jobId) => _notAssignedJobIds.contains(jobId);

  Future<List<JobOrderDto>> getHistoryJobsPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) =>
      _dao.getHistoryJobsPage(
        limit: limit,
        offset: offset,
        technicianEmail: technicianEmail,
        statusFilter: statusFilter,
        city: city,
        search: search,
      );

  /// Fetch a single remote job order safely, halting on `403 NOT_ASSIGNED`.
  Future<JobOrderDto?> fetchRemoteJobById(int jobId) async {
    if (_notAssignedJobIds.contains(jobId)) return null;
    try {
      final raw = await _api.fetchById(jobId);
      if (raw == null) return null;
      return JobOrderDto.fromJson(raw);
    } on ApiException catch (e) {
      if (e.isNotAssigned) {
        _notAssignedJobIds.add(jobId);
        clearImagesCache(jobId);
        onJobNotAssigned?.call(jobId);
        return null;
      }
      rethrow;
    }
  }

  /// Clear in-memory and disk photo caches (useful for tests, uploads, or manual refresh).
  void clearImagesCache([int? id]) {
    /*
    if (id != null) {
      _imagesCache.remove(id);
    } else {
      _imagesCache.clear();
    }
    */
    // Gene - Dec, 18, 2026: reset cached Application house front photos on full cache clear
    if (id != null) {
      _imagesCache.remove(id);
    } else {
      _imagesCache.clear();
      ApplicationPhotoService.instance.clearCache();
    }
    unawaited(RemotePhotoCacheService.instance.invalidate('job_orders', id));
  }

  /// Fetches photo proofs and signature for a Job Order from GET /api/JobOrders/{id}/GetJobOrderImage.
  Future<JobOrderImagesDto?> getJobOrderImages(
    int jobId, {
    bool forceRefresh = false,
  }) async {
    if (_notAssignedJobIds.contains(jobId) && !forceRefresh) {
      return null;
    }
    // Gene - Nov, 28, 2026: Use lazy disk cache + pending_attachments local overlay so photos work offline without polling or Base64 in ps_crud.
    JobOrderImagesDto? baseDto;
    if (forceRefresh) {
      _imagesCache.remove(jobId);
      _notAssignedJobIds.remove(jobId);
    } else if (_imagesCache.containsKey(jobId)) {
      baseDto = _imagesCache[jobId];
    } else {
      final diskJson = await RemotePhotoCacheService.instance
          .readCachedJson('job_orders', jobId);
      if (diskJson != null) {
        baseDto = JobOrderImagesDto.fromJson(diskJson);
        _imagesCache[jobId] = baseDto;
      }
    }

    if (baseDto == null || forceRefresh) {
      try {
        final data = await _api.fetchImages(jobId);
        if (data != null) {
          final dto = JobOrderImagesDto.fromJson(data);
          baseDto = dto;
          _imagesCache[jobId] = dto;
          unawaited(
            RemotePhotoCacheService.instance
                .writeCachedJson('job_orders', jobId, dto.toJson()),
          );
        }
      } on ApiException catch (e) {
        if (e.isNotAssigned) {
          _notAssignedJobIds.add(jobId);
          clearImagesCache(jobId);
          onJobNotAssigned?.call(jobId);
          return null;
        }
        if (baseDto == null) {
          final diskJson = await RemotePhotoCacheService.instance
              .readCachedJson('job_orders', jobId);
          if (diskJson != null) {
            baseDto = JobOrderImagesDto.fromJson(diskJson);
          }
        }
      } catch (_) {
        if (baseDto == null) {
          final diskJson = await RemotePhotoCacheService.instance
              .readCachedJson('job_orders', jobId);
          if (diskJson != null) {
            baseDto = JobOrderImagesDto.fromJson(diskJson);
          }
        }
      }
    }

    final merged = await _overlayPendingJobImages(jobId, baseDto);
    if (merged != null) {
      _imagesCache[jobId] = merged;
    }
    return merged;
  }

  /*
  // Gene - Dec, 13, 2026: mark job as reassigned on 403 NOT_ASSIGNED without triggering logout or DB clear
  void _handleBestEffortTimingError(int jobId, ApiException e) {
    if (e.isNotAssigned) {
      _notAssignedJobIds.add(jobId);
      clearImagesCache(jobId);
      onJobNotAssigned?.call(jobId);
    }
  }
  */

  Future<JobOrderImagesDto?> _overlayPendingJobImages(
    int jobId,
    JobOrderImagesDto? baseDto,
  ) async {
    final attDao = pendingAttachments;
    if (attDao == null) return baseDto;
    final items = await attDao.getAllForEntity('job_orders', '$jobId');
    if (items.isEmpty) return baseDto;

    var setup = baseDto?.setupImage;
    var sig = baseDto?.clientSignature;
    var contract = baseDto?.signedContractImage;
    var box = baseDto?.boxReadingImage;
    var router = baseDto?.routerReadingImage;
    var portLabel = baseDto?.portLabelImage;
    // Gene - Dec, 15, 2026: overlay pending speedtest_image attachments on JO images
    var speedtest = baseDto?.speedtestImage;
    var house = baseDto?.houseFront;

    Future<JobOrderImageFileDto?> decodeAttachment(
      PendingAttachment att,
    ) async {
      if (att.deleteFlag) return null;
      final path = att.filePath?.trim();
      if (path == null || path.isEmpty) return null;
      try {
        final f = File(path);
        if (!await f.exists()) return null;
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) return null;
        final isPng = path.toLowerCase().endsWith('.png') ||
            att.slotName == 'client_signature';
        return JobOrderImageFileDto(
          fileContents: base64Encode(bytes),
          contentType: isPng ? 'image/png' : 'image/jpeg',
          fileDownloadName: '${att.slotName}.${isPng ? 'png' : 'jpg'}',
        );
      } catch (_) {
        return null;
      }
    }

    for (final att in items) {
      final overrideFile = await decodeAttachment(att);
      switch (att.slotName) {
        case 'setup_image':
          setup = att.deleteFlag ? null : (overrideFile ?? setup);
          break;
        case 'client_signature':
          sig = att.deleteFlag ? null : (overrideFile ?? sig);
          break;
        case 'signed_contract_image':
          contract = att.deleteFlag ? null : (overrideFile ?? contract);
          break;
        case 'box_reading_image':
          box = att.deleteFlag ? null : (overrideFile ?? box);
          break;
        case 'router_reading_image':
          router = att.deleteFlag ? null : (overrideFile ?? router);
          break;
        case 'port_label_image':
          portLabel = att.deleteFlag ? null : (overrideFile ?? portLabel);
          break;
        case 'speedtest_image':
          speedtest = att.deleteFlag ? null : (overrideFile ?? speedtest);
          break;
        case 'house_front':
          house = att.deleteFlag ? null : (overrideFile ?? house);
          break;
      }
    }

    /*
    return JobOrderImagesDto(
      setupImage: setup,
      clientSignature: sig,
      signedContractImage: contract,
      boxReadingImage: box,
      routerReadingImage: router,
      portLabelImage: portLabel,
      houseFront: house,
    );
    */
    return JobOrderImagesDto(
      setupImage: setup,
      clientSignature: sig,
      signedContractImage: contract,
      boxReadingImage: box,
      routerReadingImage: router,
      portLabelImage: portLabel,
      speedtestImage: speedtest,
      houseFront: house,
      installationLandmark: baseDto?.installationLandmark,
    );
  }

  /// Watch reactive stream of all jobs directly from the local database
  Stream<List<JobOrderDto>> watchJobs() => _dao.watchAllJobs();

  // Gene - Dec, 13, 2026: expose direct local read so post-save UI reloads immediately without waiting on stream throttles
  Future<List<JobOrderDto>> getAllJobs() => _dao.getAllJobs();

  /// Pull the job orders the technician can act on or look back at, and
  /// bring the cache in line with them.
  ///
  /// Uses `GET /JobOrders/status-assigned` with `assignedEmail` so the server
  /// returns only this technician's jobs across `Scheduled`, `Activated`, and
  /// `Completed`.
  ///
  /// Without [technicianEmail] nothing is pulled and the cache is left as it
  /// is. The login response carries no email, so the first seconds of a
  /// session have none; pulling unscoped then fetched every technician's
  /// history (3,900 jobs) and, because that download outlived the scoped one
  /// that followed, left them on the phone.
  ///
  /// After a successful pull, synced rows the server no longer returned (a job
  /// cancelled or reassigned by the office) are dropped. Rows with local edits
  /// still waiting to sync are never touched: neither overwritten by the
  /// server's older copy nor dropped. They are replaced by the server's
  /// version once the edit has been delivered (see [SyncWorker]).
  Future<void> fetchRemoteJobs({String? technicianEmail}) async {
    // Gene - Nov, 27, 2026: Downstream rows arrive via PowerSync streaming when replicated mode is active.
    if (_isReplicatedMode()) {
      _imagesCache.clear();
      return;
    }

    // Purge test/sample demo jobs (IDs 101-106) permanently
    await _dao.deleteSampleJobs();

    final assignedEmail = technicianEmail?.trim();
    if (assignedEmail == null || assignedEmail.isEmpty) return;

    try {
      /*
      final scheduled = await _api.fetchByStatusAssigned(
        status: JobStatus.scheduled.wireValue,
        assignedEmail: assignedEmail,
      );
      final inProgress = await _api.fetchByStatusAssigned(
        status: JobStatus.inProgress.wireValue,
        assignedEmail: assignedEmail,
      );
      final activated = await _api.fetchByStatusAssigned(
        status: JobStatus.activated.wireValue,
        assignedEmail: assignedEmail,
      );
      final completed = await _api.fetchByStatusAssigned(
        status: JobStatus.completed.wireValue,
        assignedEmail: assignedEmail,
      );
      // Rescheduled jobs are still the technician's open work; without this
      // pull a job marked Rescheduled would vanish from the phone on the
      // next refresh once the server had it.
      final rescheduled = await _api.fetchByStatusAssigned(
        status: JobStatus.rescheduled.wireValue,
        assignedEmail: assignedEmail,
      );
      */
      // Gene - Oct 3, 2026: Fetch status-assigned endpoints concurrently with Future.wait to accelerate sync from ~1s to ~150ms.
      /*
      final results = await Future.wait([
        _api.fetchByStatusAssigned(
          status: JobStatus.scheduled.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.inProgress.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.activated.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.completed.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.rescheduled.wireValue,
          assignedEmail: assignedEmail,
        ),
      ]);
      final scheduled = results[0];
      final inProgress = results[1];
      final activated = results[2];
      final completed = results[3];
      final rescheduled = results[4];
      */
      // Gene - Dec, 14, 2026: also fetch Failed jobs in REST fallback mode
      final results = await Future.wait([
        _api.fetchByStatusAssigned(
          status: JobStatus.scheduled.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.inProgress.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.activated.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.completed.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api.fetchByStatusAssigned(
          status: JobStatus.rescheduled.wireValue,
          assignedEmail: assignedEmail,
        ),
        _api
            .fetchByStatusAssigned(
              status: JobStatus.failed.wireValue,
              assignedEmail: assignedEmail,
            )
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);
      final scheduled = results[0];
      final inProgress = results[1];
      final activated = results[2];
      final completed = results[3];
      final rescheduled = results[4];
      final failed = results[5];

      final pending = await _dao.getUnsyncedIds();
      final existingJobs = await _dao.getAllJobs();
      final existingMap = {for (final j in existingJobs) j.id: j};
      final fresh = <JobOrderDto>[];
      final keep = <int>{};

      void take(JobOrderDto dto, Map<String, dynamic> raw) {
        keep.add(dto.id);
        // A pending local edit is newer than anything the server has.
        if (pending.contains(dto.id)) return;
        final existing = existingMap[dto.id];
        if (existing != null) {
          fresh.add(existing.mergeWithServer(dto, freshJson: raw));
        } else {
          fresh.add(dto);
        }
      }

      for (final item in scheduled) {
        take(JobOrderDto.fromJson(item), item);
      }
      for (final item in inProgress) {
        take(JobOrderDto.fromJson(item), item);
      }
      for (final item in activated) {
        take(JobOrderDto.fromJson(item), item);
      }
      for (final item in completed) {
        take(JobOrderDto.fromJson(item), item);
      }
      for (final item in rescheduled) {
        take(JobOrderDto.fromJson(item), item);
      }
      // Gene - Dec, 14, 2026: merge Failed job rows into local cache
      for (final item in failed) {
        take(JobOrderDto.fromJson(item), item);
      }

      if (fresh.isNotEmpty) {
        await _dao.insertAllJobs(fresh, synced: true);
      }
      /*
      if (keep.isNotEmpty) {
        await _dao.deleteSyncedJobsNotIn(keep);
      }
      */
      /*
      // Gene - Oct 3, 2026: Guard deleteSyncedJobsNotIn with keep.isNotEmpty to prevent accidental cache wipe when remote responses are empty.
      if (keep.isNotEmpty) {
        await _dao.deleteSyncedJobsNotIn(keep);
      }
      */
      // Gene - Nov, 13, 2026: Always prune synced jobs absent from verified 200 status-assigned responses (even when keep is empty) and evict stale photo cache for refreshed/deleted jobs.
      await _dao.deleteSyncedJobsNotIn(keep);
      /*
      _imagesCache.removeWhere(
        (id, _) => !pending.contains(id),
      );
      */
      // Gene - Nov, 30, 2026: Evict both memory and disk photo caches for refreshed/deleted non-pending jobs.
      for (final id in _imagesCache.keys.toList()) {
        if (!pending.contains(id)) {
          clearImagesCache(id);
        }
      }
      for (final dto in fresh) {
        if (!pending.contains(dto.id)) {
          unawaited(
            RemotePhotoCacheService.instance.invalidate('job_orders', dto.id),
          );
        }
      }
    } catch (_) {
      // Offline fallback: do not re-seed test data
    }
  }

  /// Activate a job: Scheduled -> Activated, the only transition in the field.
  ///
  /// Complete a job: Scheduled -> Completed.
  ///
  /// The completing technician's email is stamped on the record so the job
  /// appears in their history, and the install date is set if it was not
  /// already. Queued for sync like every other edit.
  /// Returns the sync attempt's outcome so the caller can tell the technician
  /// whether the office actually has the completion, rather than reporting
  /// success off the local write alone.
  /*
  Future<SyncResult> completeJob(int id, {String? technicianEmail}) async {
    final existing = await _dao.getJobById(id);
    final email = technicianEmail?.trim();
    await _dao.completeJob(
      id,
      assignedEmail: (email == null || email.isEmpty) ? null : email,
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      isSynced: false,
    );
    if (_isReplicatedMode()) {
      return SyncResult(
        success: true,
        syncedCount: 1,
        message: 'Queued via PowerSync sync.',
      );
    }
    await syncWorker.refreshPendingCount();
    return syncWorker.syncPendingJobs();
  }
  */
  // Gene - Dec, 13, 2026: resolve signed-in technician email for modified_by without touching assigned_email
  String? _resolveModifiedBy([String? explicit]) {
    final cleanExplicit = explicit?.trim() ?? '';
    if (cleanExplicit.isNotEmpty) return cleanExplicit;
    final authEmail = AuthSignals.instance.currentUser.value?.email.trim() ?? '';
    return authEmail.isNotEmpty ? authEmail : null;
  }

  // Gene - Dec, 13, 2026: stop active work_clock_sessions on complete without mutating job_orders timestamps or calling legacy updatetiming
  Future<SyncResult> completeJob(
    int id, {
    String? technicianEmail,
    String? techId,
    String? userName,
  }) async {
    final existing = await _dao.getJobById(id);
    if (existing != null && existing.isViewOnlyOrder) {
      return SyncResult(
        success: false,
        message: 'Cannot complete a rescheduled or completed job order.',
      );
    }
    final email = technicianEmail?.trim();
    final parsedUid = int.tryParse(techId?.trim() ?? '');
    try {
      await workClocks.stopActiveClockForOrder(
        entityType: WorkClockEntityType.jobOrder,
        entityId: id,
        pauseReason: WorkClockPauseReasons.completed,
        userId: parsedUid,
      );
    } catch (_) {}

    await _dao.completeJob(
      id,
      modifiedBy: _resolveModifiedBy(email),
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      isSynced: false,
    );
    await DraftStorageService.instance.clearDraft('job_report_$id');
    if (_isReplicatedMode()) {
      return SyncResult(
        success: true,
        syncedCount: 1,
        message: 'Queued via PowerSync sync.',
      );
    }
    await syncWorker.refreshPendingCount();
    return syncWorker.syncPendingJobs();
  }
  /*
  // Gene - Nov, 30, 2026: Auto-finish active work timing and log WorkTimingHistoryDao on Job Order completion without blocking offline completion.
  Future<SyncResult> completeJob(
    int id, {
    String? technicianEmail,
    String? techId,
    String? userName,
  }) async {
    final existing = await _dao.getJobById(id);
    // Gene - Dec, 8, 2026: reject completing rescheduled or already-finished job orders
    if (existing != null && existing.isViewOnlyOrder) {
      return SyncResult(
        success: false,
        message: 'Cannot complete a rescheduled or completed job order.',
      );
    }
    final email = technicianEmail?.trim();
    DateTime? start;
    DateTime? end;
    String? timingEntryId;
    if (existing != null && existing.isTimingInProgress) {
      start = normalizeTimingTimestamp(existing.startTimeStamp) ??
          DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      end = DateTime.now().toUtc();
      if (!end.isAfter(start)) {
        end = start.add(const Duration(seconds: 1));
      }
      final resolvedTechId = resolveTimingUserId(
        override: techId,
        fallbackEmail: email,
      );
      timingEntryId = await timingHistory?.recordFinish(
        orderType: WorkTimingEntry.orderTypeJobOrder,
        orderId: id,
        orderReference: existing.displayTicketNumber,
        customerName: existing.customerName,
        userId: resolvedTechId,
        userName: userName ?? resolveTimingUserName(fallbackEmail: email),
        startTime: start,
        endTime: end,
        isSynced: false,
      );
    }
    /*
    await _dao.completeJob(
      id,
      assignedEmail: (email == null || email.isEmpty) ? null : email,
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      startTimeStamp: start,
      endTimeStamp: end,
      isSynced: false,
    );
    */
    // Gene - Dec, 13, 2026: record technician email in modified_by without overwriting assigned_email
    await _dao.completeJob(
      id,
      modifiedBy: _resolveModifiedBy(email),
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      startTimeStamp: start,
      endTimeStamp: end,
      isSynced: false,
    );
    // Gene - Dec, 8, 2026: drop any saved local report draft once the job completes
    await DraftStorageService.instance.clearDraft('job_report_$id');
    if (start != null && end != null) {
      try {
        await _api.updateTiming(
          joId: id,
          techId: resolveTimingUserId(
            override: techId,
            fallbackEmail: email,
          ),
          startTime: start,
          endTime: end,
          idempotencyKey:
              'jo_${id}_update_${end.toUtc().millisecondsSinceEpoch}',
        );
        if (timingEntryId != null) {
          await timingHistory?.markSynced(timingEntryId, isSynced: true);
        }
      /*
      } catch (_) {
        // Offline or server unavailable: timing stays saved on the local row & history.
      }
      */
      // Gene - Dec, 13, 2026: record 403 NOT_ASSIGNED ownership rejections on best-effort timing update without logout
      } on ApiException catch (e) {
        _handleBestEffortTimingError(id, e);
      } catch (_) {
        // Offline or server unavailable: timing stays saved on the local row & history.
      }
    }
    if (_isReplicatedMode()) {
      return SyncResult(
        success: true,
        syncedCount: 1,
        message: 'Queued via PowerSync sync.',
      );
    }
    await syncWorker.refreshPendingCount();
    return syncWorker.syncPendingJobs();
  }
  */

  /// Activate a job: Scheduled -> Activated.
  Future<void> activateJob(int id, {String? technicianEmail}) async {
    final existing = await _dao.getJobById(id);
    // Gene - Dec, 8, 2026: ignore activation calls on rescheduled or already-finished jobs
    if (existing != null && existing.isViewOnlyOrder) return;
    /*
    final email = technicianEmail?.trim();
    await _dao.activateJob(
      id,
      assignedEmail: (email == null || email.isEmpty) ? null : email,
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      isSynced: false,
    );
    */
    // Gene - Dec, 13, 2026: record technician email in modified_by without overwriting assigned_email
    await _dao.activateJob(
      id,
      modifiedBy: _resolveModifiedBy(technicianEmail),
      installedAt: existing?.dateInstalled ?? DateTime.now(),
      isSynced: false,
    );
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }

  /// Move an open job between Scheduled and Rescheduled. A Rescheduled job
  /// carries one of [RescheduleReasons] in `statusRemarks`; going back to
  /// Scheduled clears it. Written locally first and queued like every
  /// other edit.
  /*
  Future<void> changeStatus(
    int id, {
    required JobStatus status,
    String? statusRemarks,
  }) async {
    assert(status == JobStatus.scheduled || status == JobStatus.rescheduled,
        'changeStatus only moves between the open stages');
    await _dao.updateStatusWithRemarks(
      id,
      status: status.wireValue,
      statusRemarks: status == JobStatus.rescheduled ? statusRemarks : '',
      isSynced: false,
    );
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
  */
  // Gene - Dec, 13, 2026: stop active v2 clock on reschedule without patching job_orders timing columns or calling legacy updatetiming
  /*
  Future<void> changeStatus(
    int id, {
    required JobStatus status,
    String? statusRemarks,
    String? techId,
    String? userName,
    String? technicianEmail,
  }) async {
    assert(status == JobStatus.scheduled || status == JobStatus.rescheduled,
        'changeStatus only moves between the open stages');
    final existing = await _dao.getJobById(id);
    if (existing != null && existing.isHistory) {
      throw StateError(
          'Cannot change status of a completed or activated job order.');
    }

    if (status == JobStatus.rescheduled) {
      final parsedUid = int.tryParse(techId?.trim() ?? '');
      try {
        await workClocks.stopActiveClockForOrder(
          entityType: WorkClockEntityType.jobOrder,
          entityId: id,
          pauseReason: WorkClockPauseReasons.rescheduled,
          stopNotes: statusRemarks,
          userId: parsedUid,
        );
      } catch (_) {}
    }

    await _dao.updateStatusWithRemarks(
      id,
      status: status.wireValue,
      statusRemarks: status == JobStatus.rescheduled ? statusRemarks : '',
      modifiedBy: _resolveModifiedBy(technicianEmail),
      isSynced: false,
    );
    if (status == JobStatus.rescheduled) {
      await DraftStorageService.instance.clearDraft('job_report_$id');
    }
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
  */
  // Gene - Dec, 14, 2026: handle Failed alongside Rescheduled in changeStatus
  Future<void> changeStatus(
    int id, {
    required JobStatus status,
    String? statusRemarks,
    String? onsiteRemarks,
    String? techId,
    String? userName,
    String? technicianEmail,
  }) async {
    assert(
        status == JobStatus.scheduled ||
            status == JobStatus.inProgress ||
            status == JobStatus.rescheduled ||
            status == JobStatus.failed,
        'changeStatus only supports Scheduled, In Progress, Rescheduled, or Failed');
    final existing = await _dao.getJobById(id);
    if (existing != null && existing.isHistory) {
      throw StateError(
          'Cannot change status of a completed, activated, or failed job order.');
    }

    final closesWork =
        status == JobStatus.rescheduled || status == JobStatus.failed;
    if (closesWork) {
      final parsedUid = int.tryParse(techId?.trim() ?? '');
      final stopParts = <String>[
        if (statusRemarks != null && statusRemarks.trim().isNotEmpty)
          statusRemarks.trim(),
        if (onsiteRemarks != null && onsiteRemarks.trim().isNotEmpty)
          onsiteRemarks.trim(),
      ];
      try {
        await workClocks.stopActiveClockForOrder(
          entityType: WorkClockEntityType.jobOrder,
          entityId: id,
          pauseReason: status == JobStatus.failed
              ? WorkClockPauseReasons.failed
              : WorkClockPauseReasons.rescheduled,
          stopNotes: stopParts.isEmpty ? null : stopParts.join(' · '),
          userId: parsedUid,
        );
      } catch (_) {}
    }

    await _dao.updateStatusWithRemarks(
      id,
      status: status.wireValue,
      statusRemarks: closesWork ? statusRemarks : '',
      onsiteRemarks: closesWork ? onsiteRemarks : null,
      modifiedDate: closesWork ? DateTime.now() : null,
      modifiedBy: _resolveModifiedBy(technicianEmail),
      isSynced: false,
    );
    if (closesWork) {
      await DraftStorageService.instance.clearDraft('job_report_$id');
    }
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
  /*
  // Gene - Dec, 8, 2026: reject status edits on finished jobs and stop any active timer on reschedule
  Future<void> changeStatus(
    int id, {
    required JobStatus status,
    String? statusRemarks,
    String? techId,
    String? userName,
    String? technicianEmail,
  }) async {
    assert(status == JobStatus.scheduled || status == JobStatus.rescheduled,
        'changeStatus only moves between the open stages');
    final existing = await _dao.getJobById(id);
    if (existing != null && existing.isHistory) {
      throw StateError(
          'Cannot change status of a completed or activated job order.');
    }

    DateTime? start;
    DateTime? end;
    String? timingEntryId;
    final email = technicianEmail?.trim() ?? existing?.assignedEmail?.trim();
    if (status == JobStatus.rescheduled &&
        existing != null &&
        existing.isTimingInProgress) {
      start = normalizeTimingTimestamp(existing.startTimeStamp) ??
          DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      end = DateTime.now().toUtc();
      if (!end.isAfter(start)) {
        end = start.add(const Duration(seconds: 1));
      }
      final resolvedTechId = resolveTimingUserId(
        override: techId,
        fallbackEmail: email,
      );
      timingEntryId = await timingHistory?.recordFinish(
        orderType: WorkTimingEntry.orderTypeJobOrder,
        orderId: id,
        orderReference: existing.displayTicketNumber,
        customerName: existing.customerName,
        userId: resolvedTechId,
        userName: userName ?? resolveTimingUserName(fallbackEmail: email),
        startTime: start,
        endTime: end,
        isSynced: false,
      );
    }

    /*
    await _dao.updateStatusWithRemarks(
      id,
      status: status.wireValue,
      statusRemarks: status == JobStatus.rescheduled ? statusRemarks : '',
      startTimeStamp: start,
      endTimeStamp: end,
      isSynced: false,
    );
    */
    // Gene - Dec, 13, 2026: record signed-in technician email in modified_by on status change
    await _dao.updateStatusWithRemarks(
      id,
      status: status.wireValue,
      statusRemarks: status == JobStatus.rescheduled ? statusRemarks : '',
      startTimeStamp: start,
      endTimeStamp: end,
      modifiedBy: _resolveModifiedBy(technicianEmail),
      isSynced: false,
    );
    if (status == JobStatus.rescheduled) {
      await DraftStorageService.instance.clearDraft('job_report_$id');
    }
    if (start != null && end != null) {
      try {
        await _api.updateTiming(
          joId: id,
          techId: resolveTimingUserId(
            override: techId,
            fallbackEmail: email,
          ),
          startTime: start,
          endTime: end,
          idempotencyKey:
              'jo_${id}_update_${end.toUtc().millisecondsSinceEpoch}',
        );
        if (timingEntryId != null) {
          await timingHistory?.markSynced(timingEntryId, isSynced: true);
        }
      /*
      } catch (_) {
        // Offline or server unavailable: timing stays saved on the local row and history.
      }
      */
      // Gene - Dec, 13, 2026: record 403 NOT_ASSIGNED ownership rejections on best-effort timing update without logout
      } on ApiException catch (e) {
        _handleBestEffortTimingError(id, e);
      } catch (_) {
        // Offline or server unavailable: timing stays saved on the local row and history.
      }
    }
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
  */

  /// Update the technician's on-site status locally and queue it for sync.
  Future<void> updateFieldStatus(
    int id,
    String onsiteStatus, {
    String? technicianEmail,
  }) async {
    await _dao.updateFieldStatus(
      id,
      onsiteStatus,
      modifiedBy: _resolveModifiedBy(technicianEmail),
      isSynced: false,
    );
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }

  /// Update job status locally and trigger offline sync worker
  Future<void> updateJobStatus(
    int id,
    String newStatus, {
    String? technicianEmail,
  }) async {
    // 1. Instant local optimistic update (isSynced = false)
    await _dao.updateJobStatus(
      id,
      newStatus,
      modifiedBy: _resolveModifiedBy(technicianEmail),
      isSynced: false,
    );
    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();

    // 2. Proactively trigger background sync
    unawaited(syncWorker.syncPendingJobs());
  }

  // Gene - Nov, 25, 2026: Stamp local Job Order Start time and post POST /JobOrders/createtiming.
  /*
  Future<DateTime> startJobTiming(int id, {required String techId}) async {
    final now = DateTime.now().toUtc();
    await _dao.updateJobTiming(id, startTimeStamp: now);
    try {
      await _api.createTiming(
        joId: id,
        techId: techId,
        startTime: now,
        endTime: now,
        idempotencyKey: 'jo_${id}_create_${now.toUtc().millisecondsSinceEpoch}',
      );
    } catch (_) {
      // Keep local unlock and queue via syncPendingJobs on failure.
      await _dao.updateJobTiming(id, startTimeStamp: now, isSynced: false);
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    return now;
  }

  // Gene - Nov, 25, 2026: Stamp local Job Order Finish time and send PUT /JobOrders/updatetiming.
  Future<DateTime> finishJobTiming(
    JobOrderDto job, {
    required String techId,
  }) async {
    final start = normalizeTimingTimestamp(job.startTimeStamp) ??
        DateTime.now().toUtc().subtract(const Duration(seconds: 1));
    var end = DateTime.now().toUtc();
    if (!end.isAfter(start)) {
      end = start.add(const Duration(seconds: 1));
    }
    /*
    await _dao.updateJobTiming(
      job.id,
      startTimeStamp: start,
      endTimeStamp: end,
    );
    */
    // Gene - Dec, 13, 2026: stamp modified_by when finishing job timing
    await _dao.updateJobTiming(
      job.id,
      startTimeStamp: start,
      endTimeStamp: end,
      modifiedBy: _resolveModifiedBy(),
    );
    try {
      await _api.updateTiming(
        joId: job.id,
        techId: techId,
        startTime: start,
        endTime: end,
        idempotencyKey:
            'jo_${job.id}_update_${end.toUtc().millisecondsSinceEpoch}',
      );
    } catch (_) {
      await _dao.updateJobTiming(
        job.id,
        startTimeStamp: start,
        endTimeStamp: end,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    return end;
  }
  */
  // Gene - Dec, 13, 2026: record job start and finish directly in v15 work_clock_sessions without mutating job_orders
  Future<DateTime> startJobTiming(
    int id, {
    required String techId,
    String? userName,
    String? startNotes,
  }) async {
    if (id <= 0) {
      throw ArgumentError.value(id, 'id', 'Must be a positive integer');
    }
    final existing = await _dao.getJobById(id);
    if (existing != null && !existing.canActivate) {
      throw StateError('Cannot start a rescheduled or completed job order.');
    }
    final session = await workClocks.startClock(
      entityType: WorkClockEntityType.jobOrder,
      entityId: id,
      startNotes: startNotes,
      userId: int.tryParse(techId.trim()),
    );
    return session.startedAtUtc;
  }

  Future<DateTime> finishJobTiming(
    JobOrderDto job, {
    required String techId,
    String? userName,
    String? stopNotes,
    String? pauseReason,
  }) async {
    if (job.id <= 0) {
      throw ArgumentError.value(job.id, 'job.id', 'Must be a positive integer');
    }
    final stopped = await workClocks.stopActiveClockForOrder(
      entityType: WorkClockEntityType.jobOrder,
      entityId: job.id,
      stopNotes: stopNotes,
      pauseReason: pauseReason,
      userId: int.tryParse(techId.trim()),
    );
    return stopped?.stoppedAtUtc ?? DateTime.now().toUtc();
  }
  /*
  // Gene - Nov, 26, 2026: Support restarting finished Job Orders (resetting endTimeStamp to now) and log every Start/Finish session to WorkTimingHistoryDao.
  Future<DateTime> startJobTiming(
    int id, {
    required String techId,
    String? userName,
  }) async {
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before local or API timing writes
    if (id <= 0) {
      throw ArgumentError.value(id, 'id', 'Must be a positive integer');
    }
    final existing = await _dao.getJobById(id);
    // Gene - Dec, 8, 2026: block starting rescheduled or completed job orders
    if (existing != null && !existing.canActivate) {
      throw StateError('Cannot start a rescheduled or completed job order.');
    }
    var now = DateTime.now().toUtc();
    final prevStart = normalizeTimingTimestamp(existing?.startTimeStamp);
    final prevEnd = normalizeTimingTimestamp(existing?.endTimeStamp);
    for (final prev in [prevStart, prevEnd]) {
      if (prev != null && !now.isAfter(prev)) {
        now = prev.add(const Duration(seconds: 1));
      }
    }
    /*
    await _dao.updateJobTiming(id, startTimeStamp: now, endTimeStamp: now);
    */
    // Gene - Dec, 13, 2026: stamp modified_by when recording job start time
    await _dao.updateJobTiming(
      id,
      startTimeStamp: now,
      endTimeStamp: now,
      modifiedBy: _resolveModifiedBy(),
    );
    final entryId = await timingHistory?.recordStart(
      orderType: WorkTimingEntry.orderTypeJobOrder,
      orderId: id,
      orderReference: existing?.ticketNumber ?? 'JO-$id',
      customerName: existing?.customerName ?? 'Job #$id',
      userId: techId,
      userName: userName,
      startTime: now,
      isSynced: false,
    );
    try {
      await _api.createTiming(
        joId: id,
        techId: techId,
        startTime: now,
        endTime: now,
        idempotencyKey: 'jo_${id}_create_${now.toUtc().millisecondsSinceEpoch}',
      );
      if (entryId != null) {
        await timingHistory?.markSynced(entryId, isSynced: true);
      }
    /*
    } catch (_) {
      if (_isReplicatedMode()) {
        // start_timestamp is queued via PowerSync ps_crud on job_orders.
        return now;
      }
      // Keep local unlock and queue via syncPendingJobs on failure.
      await _dao.updateJobTiming(
        id,
        startTimeStamp: now,
        endTimeStamp: now,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    */
    // Gene - Dec, 13, 2026: handle 400, 403 NOT_ASSIGNED, and 404 timing errors without wiping DB or queueing endless retries
    } on ApiException catch (e) {
      if (e.isNotAssigned || e.statusCode == 400 || e.statusCode == 404) {
        _handleBestEffortTimingError(id, e);
        rethrow;
      }
      if (_isReplicatedMode()) {
        // start_timestamp is queued via PowerSync ps_crud on job_orders.
        return now;
      }
      await _dao.updateJobTiming(
        id,
        startTimeStamp: now,
        endTimeStamp: now,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    } catch (_) {
      if (_isReplicatedMode()) {
        // start_timestamp is queued via PowerSync ps_crud on job_orders.
        return now;
      }
      // Keep local unlock and queue via syncPendingJobs on failure.
      await _dao.updateJobTiming(
        id,
        startTimeStamp: now,
        endTimeStamp: now,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    return now;
  }

  Future<DateTime> finishJobTiming(
    JobOrderDto job, {
    required String techId,
    String? userName,
  }) async {
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before local or API timing writes
    if (job.id <= 0) {
      throw ArgumentError.value(job.id, 'job.id', 'Must be a positive integer');
    }
    final start = normalizeTimingTimestamp(job.startTimeStamp) ??
        DateTime.now().toUtc().subtract(const Duration(seconds: 1));
    var end = DateTime.now().toUtc();
    if (!end.isAfter(start)) {
      end = start.add(const Duration(seconds: 1));
    }
    /*
    await _dao.updateJobTiming(
      job.id,
      startTimeStamp: start,
      endTimeStamp: end,
    );
    */
    // Gene - Dec, 13, 2026: stamp modified_by when finishing job timing
    await _dao.updateJobTiming(
      job.id,
      startTimeStamp: start,
      endTimeStamp: end,
      modifiedBy: _resolveModifiedBy(),
    );
    final entryId = await timingHistory?.recordFinish(
      orderType: WorkTimingEntry.orderTypeJobOrder,
      orderId: job.id,
      orderReference: job.ticketNumber,
      customerName: job.customerName,
      userId: techId,
      userName: userName,
      startTime: start,
      endTime: end,
      isSynced: false,
    );
    try {
      await _api.updateTiming(
        joId: job.id,
        techId: techId,
        startTime: start,
        endTime: end,
        idempotencyKey:
            'jo_${job.id}_update_${end.toUtc().millisecondsSinceEpoch}',
      );
      if (entryId != null) {
        await timingHistory?.markSynced(entryId, isSynced: true);
      }
    /*
    } catch (_) {
      if (_isReplicatedMode()) {
        // end_timestamp is queued via PowerSync ps_crud on job_orders.
        return end;
      }
      await _dao.updateJobTiming(
        job.id,
        startTimeStamp: start,
        endTimeStamp: end,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    */
    // Gene - Dec, 13, 2026: handle 400, 403 NOT_ASSIGNED, and 404 timing errors without wiping DB or queueing endless retries
    } on ApiException catch (e) {
      if (e.isNotAssigned || e.statusCode == 400 || e.statusCode == 404) {
        _handleBestEffortTimingError(job.id, e);
        rethrow;
      }
      if (_isReplicatedMode()) {
        // end_timestamp is queued via PowerSync ps_crud on job_orders.
        return end;
      }
      await _dao.updateJobTiming(
        job.id,
        startTimeStamp: start,
        endTimeStamp: end,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    } catch (_) {
      if (_isReplicatedMode()) {
        // end_timestamp is queued via PowerSync ps_crud on job_orders.
        return end;
      }
      await _dao.updateJobTiming(
        job.id,
        startTimeStamp: start,
        endTimeStamp: end,
        isSynced: false,
      );
      await syncWorker.refreshPendingCount();
      rethrow;
    }
    return end;
  }
  */

  /// Save completion report details locally and queue for sync.
  /// Does not change the job order status unless [status] is explicitly provided.
  /*
  Future<void> saveCompletionReport({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
  }) async {
  */
  /*
  // Gene - Oct 13, 2026: Added vlanId parameter to saveCompletionReport.
  Future<void> saveCompletionReport({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    int? vlanId,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
  }) async {
  */
/*
  // Gene - Oct 13, 2026: Added planId and planName parameters to saveCompletionReport to support on-site plan upgrades.
  Future<void> saveCompletionReport({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    int? vlanId,
    int? planId,
    String? planName,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    String? modifiedBy,
    Map<String, int>? materialsUsed,
  }) async {
    // Gene - Dec, 8, 2026: block saving completion reports on rescheduled or finished jobs
    final currentJob = await _dao.getJobById(id);
    if (currentJob != null && currentJob.isViewOnlyOrder) {
      throw StateError(
          'Cannot save a completion report for a rescheduled or completed job order.');
    }
    // Gene - Dec, 13, 2026: record acting technician email in modified_by without overwriting assigned_email
    final resolvedModifiedBy = _resolveModifiedBy(modifiedBy ?? assignedEmail);
    final photoStorage = PhotoStorageService.instance;
    final savedBox = await photoStorage.savePhotoLocally(boxReadingImage,
        tag: 'box_reading', entityId: id);
    final savedRouter = await photoStorage.savePhotoLocally(routerReadingImage,
        tag: 'router_reading', entityId: id);
    final savedSig = await photoStorage.savePhotoLocally(clientSignature,
        tag: 'signature', entityId: id);
    final savedSetup = await photoStorage.savePhotoLocally(setupImage,
        tag: 'setup', entityId: id);
    final savedSpeed = await photoStorage.savePhotoLocally(speedtestImage,
        tag: 'speedtest', entityId: id);
    final savedPort = await photoStorage.savePhotoLocally(portLabelImage,
        tag: 'port_label', entityId: id);
    final savedContract = await photoStorage.savePhotoLocally(
        signedContractImage,
        tag: 'signed_contract',
        entityId: id);
    final savedHouse = await photoStorage.savePhotoLocally(houseFront,
        tag: 'house_front', entityId: id);

    await _dao.updateJobCompletion(
      id: id,
      status: status,
      onsiteStatus: onsiteStatus,
      onsiteRemarks: onsiteRemarks,
      opticalPower: opticalPower,
      modemRouterSN: modemRouterSN,
      routerModel: routerModel,
      nap: nap,
      vlanId: vlanId,
      // Gene - Oct 13, 2026: Pass planId and planName to updateJobCompletion.
      planId: planId,
      planName: planName,
      boxReadingImage: savedBox,
      routerReadingImage: savedRouter,
      clientSignature: savedSig,
      setupImage: savedSetup,
      speedtestImage: savedSpeed,
      portLabelImage: savedPort,
      signedContractImage: savedContract,
      houseFront: savedHouse,
      /*
      assignedEmail: assignedEmail,
      */
      // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assigned_email on completion report
      modifiedBy: resolvedModifiedBy,
      materialsUsed: materialsUsed,
      isSynced: false,
    );

    // Gene - Nov 5, 2026: Invalidate cached photos so subsequent views fetch fresh server uploads.
    _imagesCache.remove(id);

    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
*/
/*
  // Gene - Oct 13, 2026: Added connectionType parameter to saveCompletionReport to support on-site connection type selection.
  Future<void> saveCompletionReport({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    int? vlanId,
    int? planId,
    String? planName,
    String? connectionType,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    String? modifiedBy,
    Map<String, int>? materialsUsed,
  }) async {
    // Gene - Dec, 8, 2026: block saving completion reports on rescheduled or finished jobs
    final currentJob = await _dao.getJobById(id);
    if (currentJob != null && currentJob.isViewOnlyOrder) {
      throw StateError(
          'Cannot save a completion report for a rescheduled or completed job order.');
    }
    // Gene - Dec, 13, 2026: record acting technician email in modified_by without overwriting assigned_email
    final resolvedModifiedBy = _resolveModifiedBy(modifiedBy ?? assignedEmail);
    final photoStorage = PhotoStorageService.instance;
    final savedBox = await photoStorage.savePhotoLocally(boxReadingImage,
        tag: 'box_reading', entityId: id);
    final savedRouter = await photoStorage.savePhotoLocally(routerReadingImage,
        tag: 'router_reading', entityId: id);
    final savedSig = await photoStorage.savePhotoLocally(clientSignature,
        tag: 'signature', entityId: id);
    final savedSetup = await photoStorage.savePhotoLocally(setupImage,
        tag: 'setup', entityId: id);
    final savedSpeed = await photoStorage.savePhotoLocally(speedtestImage,
        tag: 'speedtest', entityId: id);
    final savedPort = await photoStorage.savePhotoLocally(portLabelImage,
        tag: 'port_label', entityId: id);
    final savedContract = await photoStorage.savePhotoLocally(
        signedContractImage,
        tag: 'signed_contract',
        entityId: id);
    final savedHouse = await photoStorage.savePhotoLocally(houseFront,
        tag: 'house_front', entityId: id);

    await _dao.updateJobCompletion(
      id: id,
      status: status,
      onsiteStatus: onsiteStatus,
      onsiteRemarks: onsiteRemarks,
      opticalPower: opticalPower,
      modemRouterSN: modemRouterSN,
      routerModel: routerModel,
      nap: nap,
      vlanId: vlanId,
      // Gene - Oct 13, 2026: Pass planId and planName to updateJobCompletion.
      planId: planId,
      planName: planName,
      connectionType: connectionType,
      boxReadingImage: savedBox,
      routerReadingImage: savedRouter,
      clientSignature: savedSig,
      setupImage: savedSetup,
      speedtestImage: savedSpeed,
      portLabelImage: savedPort,
      signedContractImage: savedContract,
      houseFront: savedHouse,
      /*
      assignedEmail: assignedEmail,
      */
      // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assigned_email on completion report
      modifiedBy: resolvedModifiedBy,
      materialsUsed: materialsUsed,
      isSynced: false,
    );

    // Gene - Nov 5, 2026: Invalidate cached photos so subsequent views fetch fresh server uploads.
    _imagesCache.remove(id);

    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }
*/
  // Gene - Nov, 28, 2026: Accept editable lcp, port, vlan strings in saveCompletionReport per PowerSync v13.
  Future<void> saveCompletionReport({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? lcp,
    String? port,
    String? vlan,
    int? vlanId,
    int? planId,
    String? planName,
    String? connectionType,
    String? usageType,
    String? visitBy,
    String? visitWith,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    String? modifiedBy,
    Map<String, int>? materialsUsed,
  }) async {
    // Gene - Dec, 8, 2026: block saving completion reports on rescheduled or finished jobs
    final currentJob = await _dao.getJobById(id);
    if (currentJob != null && currentJob.isViewOnlyOrder) {
      throw StateError(
          'Cannot save a completion report for a rescheduled or completed job order.');
    }
    // Gene - Dec, 13, 2026: record acting technician email in modified_by without overwriting assigned_email
    final resolvedModifiedBy = _resolveModifiedBy(modifiedBy ?? assignedEmail);
    final photoStorage = PhotoStorageService.instance;
    /*
    final savedBox = await photoStorage.savePhotoLocally(boxReadingImage,
        tag: 'box_reading', entityId: id);
    final savedRouter = await photoStorage.savePhotoLocally(routerReadingImage,
        tag: 'router_reading', entityId: id);
    final savedSig = await photoStorage.savePhotoLocally(clientSignature,
        tag: 'signature', entityId: id);
    final savedSetup = await photoStorage.savePhotoLocally(setupImage,
        tag: 'setup', entityId: id);
    final savedSpeed = await photoStorage.savePhotoLocally(speedtestImage,
        tag: 'speedtest', entityId: id);
    final savedPort = await photoStorage.savePhotoLocally(portLabelImage,
        tag: 'port_label', entityId: id);
    final savedContract = await photoStorage.savePhotoLocally(
        signedContractImage,
        tag: 'signed_contract',
        entityId: id);
    final savedHouse = await photoStorage.savePhotoLocally(houseFront,
        tag: 'house_front', entityId: id);

    await _dao.updateJobCompletion(
      id: id,
      status: status,
      onsiteStatus: onsiteStatus,
      onsiteRemarks: onsiteRemarks,
      opticalPower: opticalPower,
      modemRouterSN: modemRouterSN,
      routerModel: routerModel,
      nap: nap,
      lcp: lcp,
      port: port,
      vlan: vlan,
      vlanId: vlanId,
      planId: planId,
      planName: planName,
      connectionType: connectionType,
      usageType: usageType,
      visitBy: visitBy,
      visitWith: visitWith,
      boxReadingImage: savedBox,
      routerReadingImage: savedRouter,
      clientSignature: savedSig,
      setupImage: savedSetup,
      speedtestImage: savedSpeed,
      portLabelImage: savedPort,
      signedContractImage: savedContract,
      houseFront: savedHouse,
      /*
      assignedEmail: assignedEmail,
      */
      // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assigned_email on completion report
      modifiedBy: resolvedModifiedBy,
      materialsUsed: materialsUsed,
      isSynced: false,
    );

    // Gene - Nov 5, 2026: Invalidate cached photos so subsequent views fetch fresh server uploads.
    _imagesCache.remove(id);

    if (_isReplicatedMode()) return;
    */
    // Gene - Nov, 28, 2026: In replicated PowerSync v12 mode, write compressed photos strictly to pending_attachments inside the same writeTransaction as scalar order fields (keeping speedtest_image scalar).
    if (_isReplicatedMode() && pendingAttachments != null) {
      final existing = await _dao.getJobById(id);
      final stagedAttachments =
          <({String slotName, String? filePath, bool deleteFlag})>[];

      Future<void> stageSlot(
        String slotName,
        String? incoming,
        String? previous,
      ) async {
        if (incoming == null) return;
        final clean = incoming.trim();
        if (clean.isEmpty) {
          if (previous != null && previous.trim().isNotEmpty) {
            stagedAttachments
                .add((slotName: slotName, filePath: null, deleteFlag: true));
          }
          return;
        }
        if (previous != null && clean == previous.trim()) return;
        final savedPath = await photoStorage.savePendingMediaFromValue(
          clean,
          isSignature: slotName == 'client_signature',
        );
        if (savedPath != null && savedPath.isNotEmpty) {
          stagedAttachments.add(
            (slotName: slotName, filePath: savedPath, deleteFlag: false),
          );
        }
      }

      await stageSlot(
          'box_reading_image', boxReadingImage, existing?.boxReadingImage);
      await stageSlot('router_reading_image', routerReadingImage,
          existing?.routerReadingImage);
      await stageSlot(
          'client_signature', clientSignature, existing?.clientSignature);
      await stageSlot('setup_image', setupImage, existing?.setupImage);
      await stageSlot(
          'port_label_image', portLabelImage, existing?.portLabelImage);
      // Gene - Dec, 15, 2026: queue speedtest_image as a pending attachment on JO report save
      await stageSlot(
          'speedtest_image', speedtestImage, existing?.speedtestImage);
      await stageSlot('signed_contract_image', signedContractImage,
          existing?.signedContractImage);
      await stageSlot('house_front', houseFront, existing?.houseFront);

      Future<void> writeAtomic(SqliteWriteContext? tx) async {
        await _dao.updateJobCompletion(
          id: id,
          status: status,
          onsiteStatus: onsiteStatus,
          onsiteRemarks: onsiteRemarks,
          opticalPower: opticalPower,
          modemRouterSN: modemRouterSN,
          routerModel: routerModel,
          nap: nap,
          lcp: lcp,
          port: port,
          vlan: vlan,
          vlanId: vlanId,
          planId: planId,
          planName: planName,
          connectionType: connectionType,
          usageType: usageType,
          visitBy: visitBy,
          visitWith: visitWith,
          speedtestImage: speedtestImage,
          /*
          assignedEmail: assignedEmail,
          */
          // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assigned_email on completion report
          modifiedBy: resolvedModifiedBy,
          materialsUsed: materialsUsed,
          isSynced: false,
          omitPhotoColumns: true,
          tx: tx,
        );
        if (tx != null) {
          for (final item in stagedAttachments) {
            await pendingAttachments!.upsertInTx(
              tx,
              entityType: 'job_orders',
              entityId: '$id',
              slotName: item.slotName,
              filePath: item.filePath,
              deleteFlag: item.deleteFlag,
            );
          }
        } else {
          for (final item in stagedAttachments) {
            await pendingAttachments!.upsert(
              entityType: 'job_orders',
              entityId: '$id',
              slotName: item.slotName,
              filePath: item.filePath,
              deleteFlag: item.deleteFlag,
            );
          }
        }
      }

      if (runInTransaction != null) {
        await runInTransaction!((tx) => writeAtomic(tx));
      } else {
        await writeAtomic(null);
      }
      /*
      _imagesCache.remove(id);
      */
      // Gene - Nov, 30, 2026: Evict both memory and disk photo caches when completion report photos are staged.
      clearImagesCache(id);
      return;
    }

    final savedBox = await photoStorage.savePhotoLocally(boxReadingImage,
        tag: 'box_reading', entityId: id);
    final savedRouter = await photoStorage.savePhotoLocally(routerReadingImage,
        tag: 'router_reading', entityId: id);
    final savedSig = await photoStorage.savePhotoLocally(clientSignature,
        tag: 'signature', entityId: id);
    final savedSetup = await photoStorage.savePhotoLocally(setupImage,
        tag: 'setup', entityId: id);
    final savedSpeed = await photoStorage.savePhotoLocally(speedtestImage,
        tag: 'speedtest', entityId: id);
    final savedPort = await photoStorage.savePhotoLocally(portLabelImage,
        tag: 'port_label', entityId: id);
    final savedContract = await photoStorage.savePhotoLocally(
        signedContractImage,
        tag: 'signed_contract',
        entityId: id);
    final savedHouse = await photoStorage.savePhotoLocally(houseFront,
        tag: 'house_front', entityId: id);

    await _dao.updateJobCompletion(
      id: id,
      status: status,
      onsiteStatus: onsiteStatus,
      onsiteRemarks: onsiteRemarks,
      opticalPower: opticalPower,
      modemRouterSN: modemRouterSN,
      routerModel: routerModel,
      nap: nap,
      lcp: lcp,
      port: port,
      vlan: vlan,
      vlanId: vlanId,
      planId: planId,
      planName: planName,
      connectionType: connectionType,
      usageType: usageType,
      visitBy: visitBy,
      visitWith: visitWith,
      boxReadingImage: savedBox,
      routerReadingImage: savedRouter,
      clientSignature: savedSig,
      setupImage: savedSetup,
      speedtestImage: savedSpeed,
      portLabelImage: savedPort,
      signedContractImage: savedContract,
      houseFront: savedHouse,
      /*
      assignedEmail: assignedEmail,
      */
      // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assigned_email on completion report
      modifiedBy: resolvedModifiedBy,
      materialsUsed: materialsUsed,
      isSynced: false,
    );

    // Gene - Nov 5, 2026: Invalidate cached photos so subsequent views fetch fresh server uploads.
    /*
    _imagesCache.remove(id);
    */
    // Gene - Nov, 30, 2026: Evict both memory and disk photo caches when saving completion report photos.
    clearImagesCache(id);

    if (_isReplicatedMode()) return;
    await syncWorker.refreshPendingCount();
    unawaited(syncWorker.syncPendingJobs());
  }

  /// Seed realistic demo fiber installation and repair job orders
  Future<void> seedSampleJobs() async {
    final now = DateTime.now();
    /*
    final sampleJobs = [
      JobOrderDto(
        id: 101,
        ticketNumber: 'SF-2026-0801',
        customerName: 'Rosario Mendoza',
        contactNumber: '+63 917 555 1234',
        address: 'Blk 12 Lot 4, Redwood St., Villa Verde',
        barangay: 'San Roque',
        city: 'Antipolo',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks: 'Running drop cable from NAP 04 to subscriber home.',
        opticalPower: -19.5,
        modemRouterSN: 'HWTC8829104',
        routerModel: 'Huawei HG8145V5',
        lcpId: 1,
        napId: 4,
        portId: 'Port 2',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 102,
        ticketNumber: 'SF-2026-0802',
        customerName: 'Danilo Santos',
        contactNumber: '+63 928 444 8899',
        address: 'Unit 5B, Skyline Tower, Emerald Ave.',
        barangay: 'San Antonio',
        city: 'Pasig',
        planName: 'Fiber Giga 200 Mbps',
        planId: 3,
        status: 'Scheduled',
        onsiteStatus: 'Dispatched',
        onsiteRemarks: 'Scheduled morning installation dispatch.',
        lcpId: 2,
        napId: 8,
        portId: 'Port 6',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 103,
        ticketNumber: 'SF-2026-0803',
        customerName: 'Maria Elena Cruz',
        contactNumber: '+63 919 333 4567',
        address: '45 Jasmin St., Phase 2, Greenpark Village',
        barangay: 'Manggahan',
        city: 'Pasig',
        planName: 'Fiber Basic 50 Mbps',
        planId: 1,
        status: 'Activated',
        onsiteStatus: 'Done',
        onsiteRemarks: 'Fiber termination verified. Rx power: -18.2 dBm.',
        assignedEmail: 'technician@switchfiber.ph',
        opticalPower: -18.2,
        modemRouterSN: 'ZTE8839001',
        routerModel: 'ZTE F670L',
        lcpId: 1,
        napId: 3,
        portId: 'Port 1',
        dateInstalled: now.subtract(const Duration(days: 1)),
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 104,
        ticketNumber: 'SF-2026-0804',
        customerName: 'Eduardo Bautista',
        contactNumber: '+63 908 222 1100',
        address: '77 Katipunan Ave., Loyola Heights',
        barangay: 'Loyola Heights',
        city: 'Quezon City',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Activated',
        onsiteStatus: 'Done',
        onsiteRemarks: 'Subscriber online. RADIUS account active.',
        assignedEmail: 'technician@switchfiber.ph',
        opticalPower: -17.8,
        modemRouterSN: 'HWTC4490123',
        routerModel: 'Huawei EG8145V5',
        lcpId: 3,
        napId: 12,
        portId: 'Port 5',
        dateInstalled: now.subtract(const Duration(days: 2)),
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 105,
        ticketNumber: 'SF-2026-0805',
        customerName: 'Jasmine Alcantara',
        contactNumber: '+63 918 777 3322',
        address: 'Blk 4 Lot 19, Camella Homes, Manila East Rd',
        barangay: 'San Juan',
        city: 'Taytay',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks: 'New installation scheduled. Near Guard House Gate 2.',
        lcpId: 1,
        napId: 2,
        portId: 'Port 3',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 106,
        ticketNumber: 'SF-2026-0806',
        customerName: 'Rafael De Silva',
        contactNumber: '+63 920 111 9988',
        address: 'Unit 1204, Mega Plaza, Ortigas Ave.',
        barangay: 'San Antonio',
        city: 'Pasig',
        planName: 'Fiber Giga 200 Mbps',
        planId: 3,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks:
            'Scheduled afternoon dispatch. Customer requested PM slot.',
        lcpId: 2,
        napId: 5,
        portId: 'Port 7',
        isSynced: true,
        updatedAt: now,
      ),
    ];
    */
    // Gene - Oct 13, 2026: Seeded GPS coordinates in rawJson for demo job orders to display location pins on map.
    final sampleJobs = [
      JobOrderDto(
        id: 101,
        ticketNumber: 'SF-2026-0801',
        customerName: 'Rosario Mendoza',
        contactNumber: '+63 917 555 1234',
        address: 'Blk 12 Lot 4, Redwood St., Villa Verde',
        barangay: 'San Roque',
        city: 'Antipolo',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks: 'Running drop cable from NAP 04 to subscriber home.',
        opticalPower: -19.5,
        modemRouterSN: 'HWTC8829104',
        routerModel: 'Huawei HG8145V5',
        lcpId: 1,
        napId: 4,
        portId: 'Port 2',
        rawJson: '{"coordinates": "14.6291, 121.1280"}',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 102,
        ticketNumber: 'SF-2026-0802',
        customerName: 'Danilo Santos',
        contactNumber: '+63 928 444 8899',
        address: 'Unit 5B, Skyline Tower, Emerald Ave.',
        barangay: 'San Antonio',
        city: 'Pasig',
        planName: 'Fiber Giga 200 Mbps',
        planId: 3,
        status: 'Scheduled',
        onsiteStatus: 'Dispatched',
        onsiteRemarks: 'Scheduled morning installation dispatch.',
        lcpId: 2,
        napId: 8,
        portId: 'Port 6',
        rawJson: '{"coordinates": "14.5868, 121.0625"}',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 103,
        ticketNumber: 'SF-2026-0803',
        customerName: 'Maria Elena Cruz',
        contactNumber: '+63 919 333 4567',
        address: '45 Jasmin St., Phase 2, Greenpark Village',
        barangay: 'Manggahan',
        city: 'Pasig',
        planName: 'Fiber Basic 50 Mbps',
        planId: 1,
        status: 'Activated',
        onsiteStatus: 'Done',
        onsiteRemarks: 'Fiber termination verified. Rx power: -18.2 dBm.',
        assignedEmail: 'technician@switchfiber.ph',
        opticalPower: -18.2,
        modemRouterSN: 'ZTE8839001',
        routerModel: 'ZTE F670L',
        lcpId: 1,
        napId: 3,
        portId: 'Port 1',
        dateInstalled: now.subtract(const Duration(days: 1)),
        rawJson: '{"coordinates": "14.5880, 121.0640"}',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 104,
        ticketNumber: 'SF-2026-0804',
        customerName: 'Eduardo Bautista',
        contactNumber: '+63 908 222 1100',
        address: '77 Katipunan Ave., Loyola Heights',
        barangay: 'Loyola Heights',
        city: 'Quezon City',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Activated',
        onsiteStatus: 'Done',
        onsiteRemarks: 'Subscriber online. RADIUS account active.',
        assignedEmail: 'technician@switchfiber.ph',
        opticalPower: -17.8,
        modemRouterSN: 'HWTC4490123',
        routerModel: 'Huawei EG8145V5',
        lcpId: 3,
        napId: 12,
        portId: 'Port 5',
        dateInstalled: now.subtract(const Duration(days: 2)),
        rawJson: '{"coordinates": "14.6435, 121.0715"}',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 105,
        ticketNumber: 'SF-2026-0805',
        customerName: 'Jasmine Alcantara',
        contactNumber: '+63 918 777 3322',
        address: 'Blk 4 Lot 19, Camella Homes, Manila East Rd',
        barangay: 'San Juan',
        city: 'Taytay',
        planName: 'Fiber Blast 100 Mbps',
        planId: 2,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks: 'New installation scheduled. Near Guard House Gate 2.',
        lcpId: 1,
        napId: 2,
        portId: 'Port 3',
        rawJson: '{"coordinates": "14.5710, 121.1350"}',
        isSynced: true,
        updatedAt: now,
      ),
      JobOrderDto(
        id: 106,
        ticketNumber: 'SF-2026-0806',
        customerName: 'Rafael De Silva',
        contactNumber: '+63 920 111 9988',
        address: 'Unit 1204, Mega Plaza, Ortigas Ave.',
        barangay: 'San Antonio',
        city: 'Pasig',
        planName: 'Fiber Giga 200 Mbps',
        planId: 3,
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        onsiteRemarks:
            'Scheduled afternoon dispatch. Customer requested PM slot.',
        lcpId: 2,
        napId: 5,
        portId: 'Port 7',
        rawJson: '{"coordinates": "14.5855, 121.0610"}',
        isSynced: true,
        updatedAt: now,
      ),
    ];

    await _dao.insertAllJobs(sampleJobs, synced: true);
  }
}
