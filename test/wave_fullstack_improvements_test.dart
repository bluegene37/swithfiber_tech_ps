import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' hide Column;
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/daos/service_orders_dao.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/network/network_connectivity_service.dart';
import 'package:swithfiber_tech_ps/core/services/image_capture_service.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/background_sync_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/models/lcp_nap_model.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/services/nap_port_occupancy.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/widgets/photo_capture_tile.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';
import 'package:swithfiber_tech_ps/features/shell/technician_shell.dart';
import 'package:swithfiber_tech_ps/features/shell/widgets/pending_sync_queue_sheet.dart';

final _tinyPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

final _tinyJpegBytes = Uint8List.fromList([
  0xFF, 0xD8, // SOI
  0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x0A, 0x00, 0x0A, 0x01, 0x01, 0x11, 0x00,
  0xFF, 0xD9, // EOI
]);

class _CapturedMockRequest {
  final String method;
  final Uri uri;
  final String bodyText;

  const _CapturedMockRequest({
    required this.method,
    required this.uri,
    required this.bodyText,
  });
}

class _MockGatewayAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedMockRequest req) handler;
  final List<_CapturedMockRequest> requests = [];

  _MockGatewayAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final req = _CapturedMockRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      bodyText: chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true),
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(dynamic body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

class _FakeServiceOrdersDao extends ServiceOrdersDao {
  final Stream<List<ServiceOrderDto>> stream;

  _FakeServiceOrdersDao(super.db, this.stream);

  @override
  Stream<List<ServiceOrderDto>> watchAllOrders() => stream;
}

class _FakeLcpNapRepository extends LcpNapRepository {
  final Stream<List<LcpNapDto>> stream;

  _FakeLcpNapRepository(super.dao, this.stream);

  @override
  Stream<List<LcpNapDto>> watchLocations() => stream;
}

class _QuietJobOrdersApi extends JobOrdersApi {
  bool failUpdates;

  _QuietJobOrdersApi({this.failUpdates = false});

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async =>
      [];

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    if (failUpdates) {
      throw Exception('Device offline');
    }
  }
}

class _FakeImagePicker extends ImagePicker {
  final XFile? fileToReturn;

  _FakeImagePicker(this.fileToReturn);

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async =>
      fileToReturn;
}

class _StubLocationService extends LocationService {
  final GeoPosition? fixedPosition;

  _StubLocationService(this.fixedPosition);

  @override
  GeoPosition? get lastKnownPosition => fixedPosition;

  @override
  Future<GeoPosition?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async =>
      fixedPosition;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocationService originalLocationService;

  setUp(() {
    ApiClient.blockNetworkForTesting = true;
    tempDir = Directory.systemTemp.createTempSync('wave_fullstack_test_');
    FlutterSecureStorage.setMockInitialValues({});
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    originalLocationService = LocationService.instance;
    SwitchFiberBackendConnector.resetForegroundSyncGuardForTesting();
  });

  tearDown(() async {
    LocationService.instance = originalLocationService;
    PhotoStorageService.instance.setDirectoryForTesting(null);
    SwitchFiberBackendConnector.resetForegroundSyncGuardForTesting();
    NetworkConnectivityService.resetInstance();
    await PowerSyncService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    ApiClient.blockNetworkForTesting = false;
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = PowerSyncDatabase(
      schema: powerSyncReplicatedSchema,
      path: p.join(
        tempDir.path,
        'rep_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    await db.initialize();
    return db;
  }

  group('1. JobOrderDto field preservation & fromRow lcp fallback', () {
    test('withOffloadedPhotos preserves assignedTeamId and modifiedBy',
        () async {
      final pngDataUrl = DataUrl.encode(_tinyPngBytes, mimeType: 'image/png');
      final job = JobOrderDto(
        id: 42,
        ticketNumber: 'SF-42',
        customerName: 'Juan Dela Cruz',
        address: 'Lot 42',
        assignedTeamId: 19,
        modifiedBy: 'tech.lead@switchfiber.ph',
        setupImage: pngDataUrl,
        clientSignature: pngDataUrl,
      );

      final offloaded = await job.withOffloadedPhotos();

      expect(offloaded.setupImage, isNot(equals(pngDataUrl)));
      expect(offloaded.assignedTeamId, 19);
      expect(offloaded.modifiedBy, 'tech.lead@switchfiber.ph');
    });

    test(
        'fromRow falls back to trimmed alphanumeric lcp_id when lcp column is empty',
        () {
      final dto = JobOrderDto.fromRow({
        'id': '77',
        'ticket_number': 'SF-77',
        'customer_name': 'Maria Clara',
        'address': 'Binangonan',
        'lcp': '   ',
        'lcp_id': '  LCP 01  ',
        'raw_json': jsonEncode({'accountNo': 'ACC-7700'}),
      });

      expect(dto.lcpId, isNull);
      expect(dto.lcp, 'LCP 01');
      expect(dto.accountNo, 'ACC-7700');
    });

    test('fromRow keeps numeric lcp_id as lcpId without fabricating lcp string',
        () {
      final dto = JobOrderDto.fromRow({
        'id': '78',
        'ticket_number': 'SF-78',
        'customer_name': 'Pedro',
        'address': 'Angono',
        'lcp': null,
        'lcp_id': '12',
      });

      expect(dto.lcpId, 12);
      expect(dto.lcp, isNull);
    });
  });

  group('2. O(1) NapPortOccupancy index parity across 500+ sites/orders', () {
    test(
        'buildOccupiedPortsIndex matches unindexed countFreePorts 100% across 550 sites & orders',
        () {
      final locations = <LcpNapDto>[
        for (var i = 1; i <= 550; i++)
          LcpNapDto(
            id: i,
            lcp: 'LCP ${((i - 1) ~/ 10) + 1}'.padLeft(6, '0'),
            nap: 'NAP ${i.toString().padLeft(3, '0')}',
            lcpNap:
                'LCP ${((i - 1) ~/ 10) + 1} NAP ${i.toString().padLeft(3, '0')}',
            portTotal: i.isEven ? 16 : 8,
          ),
      ];

      final jobs = <JobOrderDto>[
        for (var i = 1; i <= 400; i++)
          JobOrderDto(
            id: 1000 + i,
            ticketNumber: 'SF-${1000 + i}',
            customerName: 'Sub $i',
            address: 'Addr $i',
            status: i % 15 == 0 ? 'Cancelled' : 'Scheduled',
            napId: (i % 550) + 1,
            nap: 'NAP ${((i % 550) + 1).toString().padLeft(3, '0')}',
            lcpId: ((i % 550) ~/ 10) + 1,
            portId: 'PORT ${((i % 8) + 1).toString().padLeft(3, '0')}',
          ),
      ];

      final serviceOrders = <ServiceOrderDto>[
        for (var i = 1; i <= 200; i++)
          ServiceOrderDto(
            id: 2000 + i,
            accountNumber: 'ACC-$i',
            fullName: 'Repair $i',
            address: 'Street $i',
            contactNumber: '09170000000',
            concern: 'LOS',
            emailAddress: 'sub@switchfiber.ph',
            supportStatus: i % 10 == 0 ? 'Resolved' : 'Open',
            visitStatus: i % 10 == 0 ? 'Done' : null,
            nap: 'NAP ${((i * 3) % 550 + 1).toString().padLeft(3, '0')}',
            lcp: locations[(i * 3) % 550].lcp,
            port: 'PORT ${((i % 7) + 2).toString().padLeft(3, '0')}',
          ),
      ];

      final index = buildOccupiedPortsIndex(
        jobs: jobs,
        serviceOrders: serviceOrders,
      );

      for (final loc in locations) {
        final expectedFree = countFreePorts(
          loc,
          jobs: jobs,
          serviceOrders: serviceOrders,
        );
        final indexedFree = countFreePorts(loc, occupiedIndex: index);
        expect(indexedFree, expectedFree, reason: 'Mismatch on site ${loc.id}');

        final expectedMap = computeNapPortOccupancy(
          location: loc,
          jobs: jobs,
          serviceOrders: serviceOrders,
        );
        final indexedMap = resolveOccupiedPorts(
          location: loc,
          occupiedIndex: index,
        );
        expect(indexedMap.keys.toSet(), expectedMap.keys.toSet(),
            reason: 'Occupied port set mismatch on site ${loc.id}');
      }
    });

    test('buildOccupiedPortsIndex incorporates usedPortsLookup sets', () {
      final loc = LcpNapDto(
        id: 1,
        lcp: 'LCP 01',
        nap: 'NAP 001',
        lcpNap: 'LCP 01 NAP 001',
        portTotal: 8,
      );
      final index = buildOccupiedPortsIndex(
        usedPortsLookup: {
          'LCP 01|NAP 001': {1, 3, 5},
        },
      );
      expect(countFreePorts(loc, occupiedIndex: index), 5);
    });
  });

  group('3. Signal stream onError & _isDisposed guards', () {
    test(
        'ServiceOrdersSignals catches stream errors in errorMessage and ignores events after dispose',
        () async {
      final db = AppDatabase.forTesting();
      final controller = StreamController<List<ServiceOrderDto>>.broadcast();
      final fakeDao = _FakeServiceOrdersDao(db, controller.stream);
      final signals = ServiceOrdersSignals(dao: fakeDao);

      try {
        controller.addError(StateError('stream boom'));
        await Future<void>.delayed(Duration.zero);
        expect(signals.errorMessage.value, contains('stream boom'));
        expect(signals.syncError.value, contains('stream boom'));

        signals.syncError.value = null;
        await signals.dispose();

        controller.add([
          ServiceOrderDto(
            id: 99,
            accountNumber: 'ACC-99',
            fullName: 'After Dispose',
            address: 'Lot 99',
            contactNumber: '0917',
            concern: 'Slow',
            emailAddress: 'after@switchfiber.ph',
            supportStatus: 'Open',
          ),
        ]);
        controller.addError(StateError('post dispose error'));
        await Future<void>.delayed(Duration.zero);

        expect(signals.allOrders.value, isEmpty);
        expect(signals.errorMessage.value, isNull);
      } finally {
        await controller.close();
        await db.close();
      }
    });

    test(
        'LcpNapSignals catches stream errors in errorMessage and ignores events after dispose',
        () async {
      final db = AppDatabase.forTesting();
      final controller = StreamController<List<LcpNapDto>>.broadcast();
      final repo =
          _FakeLcpNapRepository(db.lcpNapLocationsDao, controller.stream);
      final signals = LcpNapSignals(repo);

      try {
        controller.addError(StateError('plant stream error'));
        await Future<void>.delayed(Duration.zero);
        expect(signals.errorMessage.value, contains('plant stream error'));

        signals.errorMessage.value = null;
        await signals.dispose();

        controller.add([
          LcpNapDto(
            id: 1,
            lcp: 'LCP 01',
            nap: 'NAP 001',
            lcpNap: 'LCP 01 NAP 001',
          ),
        ]);
        controller.addError(StateError('ignored after dispose'));
        await Future<void>.delayed(Duration.zero);

        expect(signals.allLocations.value, isEmpty);
        expect(signals.errorMessage.value, isNull);
      } finally {
        await controller.close();
        await db.close();
      }
    });
  });

  group(
      '4. Connector permanent 4xx attachment cleanup, safe 403 & cross-isolate guard',
      () {
    test(
        'permanent 4xx on multipart upload logs to SyncErrorLogsDao and deletes orphaned pending_attachments',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final adapter = _MockGatewayAdapter(
        (_) async => _jsonResponse(
          {'message': 'Invalid optical payload'},
          statusCode: 400,
        ),
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-token',
        });

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) VALUES (?, ?, ?, ?, ?)',
          ['501', 'SF-501', 'Ana', 'Street 1', 'Scheduled'],
        );
        final seedTx = await db.getNextCrudTransaction();
        await seedTx?.complete();

        final pendingPath = await PhotoStorageService.instance
            .savePendingMediaBytes(_tinyJpegBytes, extension: 'jpg');
        await appDb.pendingAttachmentsDao.upsert(
          entityType: 'job_orders',
          entityId: '501',
          slotName: 'setup_image',
          filePath: pendingPath,
        );
        await db.execute(
          'UPDATE job_orders SET onsite_remarks = ? WHERE id = ?',
          ['Bad payload test', '501'],
        );

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://sync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          errorLog: appDb.syncErrorLogsDao,
        );

        await connector.uploadData(db);

        expect(await appDb.pendingAttachmentsDao.countPending(), 0);
        expect(File(pendingPath).existsSync(), isFalse);
        expect(await db.getCrudBatch(limit: 10), isNull);

        final logs = await appDb.syncErrorLogsDao.getAll(onlyUnresolved: true);
        expect(logs, hasLength(1));
        expect(logs.first.statusCode, 400);

        // Next uploadData must not loop infinitely on standalone pending_attachments.
        adapter.requests.clear();
        await connector.uploadData(db);
        expect(adapter.requests, isEmpty);
      } finally {
        await appDb.close();
      }
    });

    test(
        'safe 403 batch handling preserves local rows on arbitrary 403 policy errors and deletes on 409 / 403 NOT_ASSIGNED',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var statusToReturn = 403;
      var codeToReturn = 'POLICY_DENIED';

      final adapter = _MockGatewayAdapter(
        (_) async => _jsonResponse(
          {'code': codeToReturn, 'message': 'Denied ($codeToReturn)'},
          statusCode: statusToReturn,
        ),
      );
      final connector = SwitchFiberBackendConnector(
        endpoint: 'https://sync.example.com',
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: Dio()..httpClientAdapter = adapter,
        ),
        syncConflicts: appDb.syncConflictsDao,
        errorLog: appDb.syncErrorLogsDao,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-token',
        });

        // 1. Arbitrary 403 policy error on order_materials MUST preserve local row.
        await db.execute(
          "INSERT INTO order_materials (id, entity_type, entity_id, item_id, quantity_input, input_unit, action_type) "
          "VALUES ('mat-policy-1', 'JOB_ORDER', '10', '5', 2, 'PCS', 'CONSUMED')",
        );
        await connector.uploadData(db);
        final preserved = await db.getOptional(
          "SELECT id FROM order_materials WHERE id = 'mat-policy-1'",
        );
        expect(preserved, isNotNull);

        // 2. Explicit 403 NOT_ASSIGNED deletes rejected local PUT row.
        codeToReturn = 'NOT_ASSIGNED';
        await db.execute(
          "INSERT INTO order_materials (id, entity_type, entity_id, item_id, quantity_input, input_unit, action_type) "
          "VALUES ('mat-unassigned-2', 'JOB_ORDER', '11', '5', 1, 'PCS', 'CONSUMED')",
        );
        await connector.uploadData(db);
        final deletedNotAssigned = await db.getOptional(
          "SELECT id FROM order_materials WHERE id = 'mat-unassigned-2'",
        );
        expect(deletedNotAssigned, isNull);

        // 3. Explicit 409 conflict deletes rejected local PUT row.
        statusToReturn = 409;
        codeToReturn = 'CANCELLED';
        await db.execute(
          "INSERT INTO order_materials (id, entity_type, entity_id, item_id, quantity_input, input_unit, action_type) "
          "VALUES ('mat-cancel-3', 'JOB_ORDER', '12', '5', 1, 'PCS', 'CONSUMED')",
        );
        await connector.uploadData(db);
        final deletedConflict = await db.getOptional(
          "SELECT id FROM order_materials WHERE id = 'mat-cancel-3'",
        );
        expect(deletedConflict, isNull);
      } finally {
        await appDb.close();
      }
    });

    test(
        'cross-isolate foreground sync marker causes BackgroundSyncService to skip duplicate uploadData',
        () async {
      final db = await openReplicatedDb();
      var uploadInvoked = false;
      final connector = SwitchFiberBackendConnector(
        gatewayUrl: 'https://gateway.example.com',
        endpoint: 'https://powersync.example.com',
        onUpload: (tx) async {
          uploadInvoked = true;
        },
      );
      PowerSyncService.instance.attachForTesting(
        db,
        connector: connector,
        replicatedMode: true,
      );

      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncGatewayToken: 'gw-token',
      });
      await db.execute(
        'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) VALUES (?, ?, ?, ?, ?)',
        ['901', 'SF-901', 'Test', 'Addr', 'Scheduled'],
      );

      SwitchFiberBackendConnector.registerForegroundSyncMarker();
      expect(SwitchFiberBackendConnector.isForegroundSyncActive, isTrue);

      final result = await BackgroundSyncService.runBoundedBackgroundSync();
      expect(result, isTrue);
      expect(uploadInvoked, isFalse);

      SwitchFiberBackendConnector.unregisterForegroundSyncMarker();
      expect(SwitchFiberBackendConnector.isForegroundSyncActive, isFalse);
    });

    test(
        'LcpNapLocationsDao.getLocationById resolves negative IDs directly via SQL',
        () async {
      final db = AppDatabase.forTesting();
      try {
        await db.lcpNapLocationsDao.insertOrUpdateLocation(
          LcpNapDto(
            id: -42,
            lcp: 'LCP 01',
            nap: 'NAP 042',
            lcpNap: 'LCP 01 NAP 042',
          ),
        );
        final found = await db.lcpNapLocationsDao.getLocationById(-42);
        expect(found, isNotNull);
        expect(found!.id, -42);
        expect(found.nap, 'NAP 042');
      } finally {
        await db.close();
      }
    });

    test('ApiClient.createPinnedHttpClient returns configured HttpClient', () {
      final client = ApiClient.createPinnedHttpClient(autoUncompress: true);
      expect(client.autoUncompress, isTrue);
      client.close(force: true);
    });
  });

  group('5. Photo capture zero-roundtrip & memoized PhotoCaptureTile', () {
    test(
        'ImageCaptureService.pickAsPendingMediaFile writes raw JPEG to pending_media without DataUrl roundtrip',
        () async {
      final rawInput = File(p.join(tempDir.path, 'cam.jpg'));
      await rawInput.writeAsBytes(_tinyJpegBytes, flush: true);

      final svc = ImageCaptureService(
        picker: _FakeImagePicker(XFile(rawInput.path, mimeType: 'image/jpeg')),
        locationService: _StubLocationService(
          GeoPosition(latitude: 14.469586, longitude: 121.195615),
        ),
      );

      final savedPath = await svc.pickAsPendingMediaFile(ImageSource.camera);
      expect(savedPath, isNotNull);
      expect(savedPath, contains('pending_media'));
      expect(savedPath, endsWith('.jpg'));
      expect(File(savedPath!).existsSync(), isTrue);
    });

    testWidgets(
        'PhotoCaptureTile loads local pending_media file asynchronously and renders thumbnail',
        (tester) async {
      final filePath = await tester.runAsync(
        () => PhotoStorageService.instance
            .savePendingMediaBytes(_tinyPngBytes, extension: 'png'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: 180,
              child: PhotoCaptureTile(
                label: 'Setup',
                hint: 'Installed ONT',
                icon: Icons.router_rounded,
                value: filePath,
                pick: (_) async => null,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(Image), findsOneWidget);
      expect(find.text('No GPS'), findsOneWidget);
    });
  });

  group(
      '6. UX widgets: PendingSyncQueueSheet, Shell banners & CreateReportScreen',
      () {
    testWidgets(
        'PendingSyncQueueSheet shows counts, relative timestamp, offline warning, and >=48dp Sync Now button',
        (tester) async {
      var syncTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: PendingSyncQueueSheet(
              crudCount: 3,
              attachmentsCount: 2,
              lastSyncedAt: DateTime.now().subtract(const Duration(minutes: 5)),
              isOnline: false,
              onSyncNow: () async {
                syncTapped = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pending_sync_crud_count')),
          findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pending_sync_attachments_count')),
        findsOneWidget,
      );
      expect(find.text('2'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.textContaining('Last synced 5m ago'), findsOneWidget);
      expect(find.textContaining('Offline'), findsOneWidget);

      final syncBtn = find.byKey(const ValueKey('pending_sync_now_button'));
      expect(tester.getSize(syncBtn).height, greaterThanOrEqualTo(48));

      await tester.tap(syncBtn);
      await tester.pumpAndSettle();
      expect(syncTapped, isTrue);
    });

    testWidgets(
        'TechnicianShell shows offline_status_banner, >=48dp tappable pending_uploads_pill opening PendingSyncQueueSheet, and preserves tab state',
        (tester) async {
      final connController = StreamController<bool>.broadcast();
      NetworkConnectivityService.instance.initialize(
        connectionStream: connController.stream,
        initialConnected: false,
      );
      addTearDown(() => connController.close());

      final db = AppDatabase.forTesting();
      final jobsApi = _QuietJobOrdersApi(failUpdates: true);
      final jobs = JobsSignals(JobRepository(db.jobOrdersDao, api: jobsApi));
      final lcpNap = LcpNapSignals(LcpNapRepository(db.lcpNapLocationsDao));
      final auth = AuthSignals.instance;
      auth.currentUser.value = UserModel(
        id: 1,
        username: 'tech',
        fname: 'Tech',
        lname: 'One',
        email: 'tech1@switchfiber.ph',
      );

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 55,
            ticketNumber: 'SF-55',
            customerName: 'Offline Sub',
            address: 'Lot 55',
            status: 'Scheduled',
            assignedEmail: 'tech1@switchfiber.ph',
            isSynced: false,
            updatedAt: DateTime.now(),
          ),
          synced: false,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: TechnicianShell(
              authSignals: auth,
              jobsSignals: jobs,
              lcpNapSignals: lcpNap,
              enableAutoSync: false,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final offlineBanner = find.byKey(const ValueKey('offline_status_banner'));
      expect(offlineBanner, findsOneWidget);
      expect(find.text('Offline — changes saved locally'), findsOneWidget);

      final pendingPill = find.byKey(const ValueKey('pending_uploads_pill'));
      expect(pendingPill, findsOneWidget);
      expect(tester.getSize(pendingPill).height, greaterThanOrEqualTo(48));

      await tester.tap(pendingPill);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Pending Sync Queue'), findsOneWidget);
      expect(find.byKey(const ValueKey('pending_sync_now_button')),
          findsOneWidget);

      // Dismiss queue sheet
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Switch to Plant tab, type search query, switch to Tools and back -> search text preserved!
      await tester.tap(find.text('Plant'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final plantSearch = find.byType(TextField).first;
      await tester.enterText(plantSearch, 'Batingan');
      await tester.pump();

      await tester.tap(find.text('Tools'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Plant'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Batingan'), findsOneWidget);

      // Online transition hides offline_status_banner.
      await tester.runAsync(() async {
        connController.add(true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(offlineBanner, findsNothing);

      await tester.runAsync(() async {
        await jobs.dispose();
        await lcpNap.dispose();
        await db.close();
      });
    });

    testWidgets(
        'SettingsScreen displays Last Synced row and CreateReportScreen shows Account No., Locate me (>=48dp), remarks maxLength 255, and LCP-filtered NAP toggle',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobsApi = _QuietJobOrdersApi(failUpdates: true);
      final jobs = JobsSignals(JobRepository(db.jobOrdersDao, api: jobsApi));
      final lcpNap = LcpNapSignals(LcpNapRepository(db.lcpNapLocationsDao));
      final job = JobOrderDto(
        id: 88,
        ticketNumber: 'T-88',
        customerName: 'Report Customer',
        address: 'Lot 88',
        status: 'Scheduled',
        startTimeStamp: DateTime.utc(2026, 12, 1, 8, 0),
        rawJson: jsonEncode({'accountNo': 'ACC-8800'}),
      );

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(job);
        await db.lcpNapLocationsDao.insertAllLocations([
          LcpNapDto(
            id: 1,
            lcp: 'LCP 01',
            nap: 'NAP 001',
            lcpNap: 'LCP 01 NAP 001',
            portTotal: 8,
            coordinates: '14.470000, 121.196000',
          ),
          LcpNapDto(
            id: 2,
            lcp: 'LCP 02',
            nap: 'NAP 002',
            lcpNap: 'LCP 02 NAP 002',
            portTotal: 8,
            coordinates: '14.480000, 121.200000',
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      final reportSignals = ReportSignals()
        ..setJobOrder(job)
        ..lcp.value = 'LCP 01';

      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateReportScreen(
            jobsSignals: jobs,
            reportSignals: reportSignals,
            pickImage: (_) async => null,
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();

      // Account No. label shown when job.accountNo is distinct from displayTicketNumber
      expect(
        find.byKey(const ValueKey('report_account_no_label')),
        findsOneWidget,
      );
      expect(find.text('Account No. ACC-8800'), findsOneWidget);

      // Locate me button >= 48dp when no coordinates exist yet
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('report_locate_me_button')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final locateBtn = find.byKey(const ValueKey('report_locate_me_button'));
      expect(locateBtn, findsOneWidget);
      expect(tester.getSize(locateBtn).height, greaterThanOrEqualTo(48));

      // NAP dropdown filters to LCP 01 NAPs with >= 48dp Show all NAPs toggle
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('nap_dropdown_field')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('nap_dropdown_field')));
      await tester.pumpAndSettle();

      expect(find.text('NAP 001'), findsOneWidget);
      expect(find.text('NAP 002'), findsNothing);
      final showAllBtn = find.byKey(const ValueKey('picker_show_all_toggle'));
      expect(showAllBtn, findsOneWidget);
      expect(tester.getSize(showAllBtn).height, greaterThanOrEqualTo(48));

      await tester.tap(showAllBtn);
      await tester.pumpAndSettle();
      expect(find.text('NAP 002'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Remarks TextFormField enforces maxLength: 255
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('remarks_toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('remarks_toggle')));
      await tester.pumpAndSettle();

      final remarksFields = find.byType(TextField);
      final has255Max = tester
          .widgetList<TextField>(remarksFields)
          .any((f) => f.maxLength == 255);
      expect(has255Max, isTrue);

      // Verify SettingsScreen displays Last Synced row
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: SettingsScreen(
            authSignals: AuthSignals.instance,
            jobsSignals: jobs,
            lcpNapSignals: lcpNap,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Last Synced'), findsOneWidget);
      expect(find.text('Not yet synced'), findsOneWidget);

      await tester.runAsync(() async {
        await jobs.dispose();
        await lcpNap.dispose();
        await db.close();
      });
    });
  });
}
