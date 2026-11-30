import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';

class _MockServiceOrdersApi extends ServiceOrdersApi {
  List<ServiceOrderDto> remoteOrders = [];
  Map<int, Map<String, dynamic>> updatedOrders = {};
  bool shouldFailUpdate = false;
  final List<String> callLog = [];

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async {
    callLog.add('fetchServiceOrders');
    return remoteOrders;
  }

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> body) async {
    callLog.add('updateServiceOrder:$id');
    if (shouldFailUpdate) {
      throw Exception('Network unreachable');
    }
    updatedOrders[id] = body;
    return true;
  }
}

void main() {
  /*
  late AppDatabase db;
  late _MockServiceOrdersApi mockApi;
  late Directory tempDir;
  */
  // Gene - Oct 3, 2026: Ensure TestWidgetsFlutterBinding is initialized and add condition-based waiting helper to prevent race conditions during DB stream emissions.
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late _MockServiceOrdersApi mockApi;
  late Directory tempDir;

  Future<void> waitForCondition(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 3),
    Duration pollInterval = const Duration(milliseconds: 10),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) break;
      await Future<void>.delayed(pollInterval);
    }
  }

  setUp(() {
    db = AppDatabase.forTesting();
    mockApi = _MockServiceOrdersApi();
    tempDir = Directory.systemTemp.createTempSync('service_orders_test_');
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  final dummyOrder = ServiceOrderDto(
    id: 501,
    accountNumber: 'SO-2026-001',
    fullName: 'Maria Santos',
    contactNumber: '09171234567',
    emailAddress: 'maria@example.com',
    address: '123 Rizal St, Antipolo',
    concern: 'No Connection',
    priorityLevel: 'Urgent',
    supportStatus: 'Open',
    visitStatus: 'Scheduled',
  );

  test('ServiceOrdersDao inserts, reads, and updates orders', () async {
    final dao = db.serviceOrdersDao;
    expect(await dao.getAllOrders(), isEmpty);

    await dao.insertOrUpdateOrder(dummyOrder, synced: true);
    final loaded = await dao.getOrderById(501);
    expect(loaded, isNotNull);
    expect(loaded!.accountNumber, 'SO-2026-001');
    expect(loaded.isSynced, isTrue);

    // Watch stream receives updates
    final initialList = await dao.watchAllOrders().first;
    expect(initialList.length, 1);

    // Update with unsynced change
    await dao.insertOrUpdateOrder(
      dummyOrder.copyWith(visitStatus: 'Done'),
      synced: false,
    );

    expect(await dao.countUnsynced(), 1);
    final unsynced = await dao.getUnsyncedOrders();
    expect(unsynced.single.id, 501);
    expect(unsynced.single.visitStatus, 'Done');
    expect(unsynced.single.isSynced, isFalse);

    // Mark as synced
    await dao.markAsSynced(501);
    expect(await dao.countUnsynced(), 0);
  });

  test('ServiceOrdersDao deletes synced orders while preserving unsynced edits',
      () async {
    final dao = db.serviceOrdersDao;

    // Order 501 is synced; Order 502 has an unsynced local edit
    await dao.insertOrUpdateOrder(dummyOrder, synced: true);
    await dao.insertOrUpdateOrder(
      dummyOrder.copyWith(id: 502, accountNumber: 'SO-002'),
      synced: false,
    );

    // Server returns only order 503 (501 and 502 are not returned)
    await dao.deleteSyncedOrdersNotIn({503});

    // 501 was synced and not in keepIds -> deleted
    expect(await dao.getOrderById(501), isNull);
    // 502 has local unsynced edit -> preserved!
    expect(await dao.getOrderById(502), isNotNull);
  });

  test('ServiceOrdersSignals fetchRemote populates the local database',
      () async {
    final dao = db.serviceOrdersDao;
    mockApi.remoteOrders = [dummyOrder];

    final signals = ServiceOrdersSignals(api: mockApi, dao: dao);
    addTearDown(signals.dispose);

    await signals.fetchRemote();
    /*
    await Future<void>.delayed(const Duration(milliseconds: 50));
    */
    // Gene - Oct 3, 2026: Replaced fixed 50ms delay with condition-based waiting for DB stream emission to eliminate CI runner flakiness.
    await waitForCondition(() => signals.allOrders.value.isNotEmpty);

    expect(signals.allOrders.value.length, 1);
    expect(signals.allOrders.value.single.id, 501);
    expect(signals.totalCount.value, 1);
    expect(signals.urgentCount.value, 1);

    // Verify written to the local database
    final fromDb = await dao.getOrderById(501);
    expect(fromDb, isNotNull);
    expect(fromDb!.fullName, 'Maria Santos');
  });

  test(
      'ServiceOrdersSignals submitCompletion saves locally and offloads photos',
      () async {
    final dao = db.serviceOrdersDao;
    final signals = ServiceOrdersSignals(api: mockApi, dao: dao);
    addTearDown(signals.dispose);

    final dummyPngBytes =
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    final signatureDataUrl =
        DataUrl.encode(dummyPngBytes, mimeType: 'image/png');

    final updated = dummyOrder.copyWith(
      visitStatus: 'Done',
      visitRemarks: 'Fiber splice replaced.',
      clientSignature: signatureDataUrl,
    );

    final success = await signals.submitCompletion(updated);
    expect(success, isTrue);

    // Order was saved to the local database
    final inDb = await dao.getOrderById(501);
    expect(inDb, isNotNull);
    expect(inDb!.visitStatus, 'Done');
    expect(inDb.isSynced, isFalse);

    // Signature was offloaded from Base64 string to a local .png file!
    expect(inDb.clientSignature, isNotNull);
    expect(inDb.clientSignature, endsWith('.png'));
    expect(inDb.clientSignature, startsWith(tempDir.path));
    expect(File(inDb.clientSignature!).existsSync(), isTrue);

    // Background sync worker ran and uploaded the payload back to API with resolved data URL
    while (signals.syncWorker!.isSyncing.value) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (!mockApi.updatedOrders.containsKey(501)) {
      await signals.syncWorker!.syncPendingOrders();
    }
    expect(mockApi.updatedOrders.containsKey(501), isTrue);
    final uploadedPayload = mockApi.updatedOrders[501]!;
    expect(uploadedPayload['clientSignature'], signatureDataUrl);

    // Now marked as synced in Drift
    final syncedRow = await dao.getOrderById(501);
    expect(syncedRow!.isSynced, isTrue);
  });

  test(
      'ServiceOrdersSignals fetchRemote flushes pending orders before pulling remote',
      () async {
    final dao = db.serviceOrdersDao;
    final signals = ServiceOrdersSignals(api: mockApi, dao: dao);
    addTearDown(signals.dispose);

    // Seed order in DB as unsynced
    final pending = dummyOrder.copyWith(
      isSynced: false,
      visitStatus: 'Done',
      visitRemarks: 'Repaired offline',
    );
    await dao.insertOrUpdateOrder(pending, synced: false);
    await signals.syncWorker!.refreshPendingCount();
    expect(signals.syncWorker!.pendingCount.value, 1);

    mockApi.callLog.clear();
    mockApi.remoteOrders = [pending.copyWith(isSynced: true)];

    await signals.fetchRemote();
    /*
    await Future<void>.delayed(const Duration(milliseconds: 50));
    */
    // Gene - Oct 3, 2026: Replaced fixed 50ms delay with condition-based waiting for pending queue flush.
    await waitForCondition(() => signals.syncWorker!.pendingCount.value == 0);

    expect(signals.syncWorker!.pendingCount.value, 0);
    expect(mockApi.callLog, contains('updateServiceOrder:501'));
    expect(mockApi.callLog, contains('fetchServiceOrders'));
    final updateIdx = mockApi.callLog.indexOf('updateServiceOrder:501');
    final fetchIdx = mockApi.callLog.indexOf('fetchServiceOrders');
    expect(updateIdx, lessThan(fetchIdx),
        reason:
            'Pending service orders must flush before fetching remote list');
    final inDb = await dao.getOrderById(501);
    expect(inDb!.isSynced, isTrue);
  });

  test(
      'ServiceOrdersSignals fetchRemote scopes to technicianEmail and excludes foreign tickets',
      () async {
    final dao = db.serviceOrdersDao;
    final myOrder = dummyOrder.copyWith(
      id: 601,
      accountNumber: 'SO-601',
      assignedEmail: 'tech@switchfiber.ph',
    );
    final foreignOrder = dummyOrder.copyWith(
      id: 602,
      accountNumber: 'SO-602',
      assignedEmail: 'other.tech@switchfiber.ph',
    );
    mockApi.remoteOrders = [myOrder, foreignOrder];

    final signals = ServiceOrdersSignals(api: mockApi, dao: dao);
    addTearDown(signals.dispose);

    await signals.fetchRemote(technicianEmail: 'tech@switchfiber.ph');
    /*
    await Future<void>.delayed(const Duration(milliseconds: 50));
    */
    // Gene - Oct 3, 2026: Replaced fixed 50ms delay with condition-based waiting for reactive DB stream emission to populate allOrders.
    await waitForCondition(() => signals.allOrders.value.isNotEmpty);

    expect(signals.allOrders.value.length, 1);
    expect(signals.allOrders.value.single.id, 601);
    expect(signals.filteredOrders.value.length, 1);
    expect(signals.filteredOrders.value.single.id, 601);
    expect(signals.totalCount.value, 1);

    // Verify only the technician's order was written to SQLite
    final fromDbMy = await dao.getOrderById(601);
    final fromDbOther = await dao.getOrderById(602);
    expect(fromDbMy, isNotNull);
    expect(fromDbOther, isNull,
        reason: 'Foreign technician ticket must not be cached in local db');
  });

  test(
      'ServiceOrdersSignals filteredOrders filters by technicianEmail when onlyAssignedToMe is true',
      () {
    final signals = ServiceOrdersSignals();
    addTearDown(signals.dispose);

    final myOrder = dummyOrder.copyWith(
      id: 701,
      assignedEmail: 'tech@switchfiber.ph',
    );
    final foreignOrder = dummyOrder.copyWith(
      id: 702,
      assignedEmail: 'someone.else@switchfiber.ph',
    );

    signals.allOrders.value = [myOrder, foreignOrder];
    signals.technicianEmail.value = 'tech@switchfiber.ph';

    expect(signals.onlyAssignedToMe.value, isTrue);
    expect(signals.filteredOrders.value.length, 1);
    expect(signals.filteredOrders.value.single.id, 701);
    expect(signals.totalCount.value, 1);

    // When onlyAssignedToMe is disabled, all orders show
    signals.onlyAssignedToMe.value = false;
    expect(signals.filteredOrders.value.length, 2);
    expect(signals.totalCount.value, 2);
  });

  // Gene - Nov, 13, 2026: Regression test verifying synced service orders are pruned when the live API returns an empty list while preserving unsynced local rows.
  test(
      'ServiceOrdersSignals fetchRemote prunes last synced order when server returns empty list',
      () async {
    final dao = db.serviceOrdersDao;
    mockApi.remoteOrders = [dummyOrder];

    final signals = ServiceOrdersSignals(api: mockApi, dao: dao);
    addTearDown(signals.dispose);

    await signals.fetchRemote();
    await waitForCondition(() => signals.allOrders.value.length == 1);

    // Add an unsynced local order 502, then delete 501 on live (server returns [])
    await dao.insertOrUpdateOrder(
      dummyOrder.copyWith(id: 502, accountNumber: 'SO-502'),
      synced: false,
    );
    mockApi.remoteOrders = [];
    mockApi.shouldFailUpdate = true;

    await signals.fetchRemote();
    await waitForCondition(() => signals.allOrders.value.length == 1);

    expect(await dao.getOrderById(501), isNull);
    expect(await dao.getOrderById(502), isNotNull);
  });
}
