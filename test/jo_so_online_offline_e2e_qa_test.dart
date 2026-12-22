// Gene - Nov, 30, 2026: End-to-end online & offline QA regression suite covering JO/SO filtering parity, multipart photo/signature uploads, concurrent in-flight sync coalescing & guards, disk photo cache invalidation, work timing lifecycle, PowerSync replicated sync, and responsive/theme/tap-target checks.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Gene - Dec, 19, 2026: use app-owned GeoPosition instead of geolocator Position
// import 'package:geolocator/geolocator.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' show PowerSyncDatabase;
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
// Gene - Dec, 13, 2026: import WorkClock v2 models for QA timing assertions
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
/*
import 'package:swithfiber_tech_ps/core/database/models/work_timing_entry.dart';
*/
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/network/network_connectivity_service.dart';
import 'package:swithfiber_tech_ps/core/network/network_exceptions.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/remote_photo_cache_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/sync_worker.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_site_photos_card.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/widgets/signature_pad.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_site_photos_card.dart';

const String _techEmail = 'tech@example.com';
const String _otherEmail = 'other@example.com';

const String _validJpegBase64 =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQY'
    'GBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYa'
    'KCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAAR'
    'CABAAEADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAA'
    'AgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkK'
    'FhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWG'
    'h4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl'
    '5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREA'
    'AgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYk'
    'NOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOE'
    'hYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
    '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDGooorxj9aCiiigAooooAKKKKACiiigAoo'
    'ooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKACiiigAooooAKKKKAP//Z';

final String _validJpegDataUrl = 'data:image/jpeg;base64,$_validJpegBase64';

final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

final String _validPngDataUrl =
    DataUrl.encode(_validPngBytes, mimeType: 'image/png');

Future<void> _waitUntil(
  FutureOr<bool> Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(await predicate(), isTrue, reason: 'Condition timed out');
}

class _FixedLocationService extends LocationService {
  final GeoPosition _pos;
  _FixedLocationService(this._pos);

  @override
  GeoPosition? get lastKnownPosition => _pos;

  @override
  Future<GeoPosition?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async =>
      _pos;
}

Map<String, dynamic> _joJson(
  int id, {
  String status = 'Scheduled',
  String? onsiteStatus,
  String? assignedEmail = _techEmail,
  DateTime? dateInstalled,
  DateTime? startTimeStamp,
  DateTime? endTimeStamp,
  String? modemRouterSN,
  String? clientSignature,
  String? signedContractImage,
  String? setupImage,
  String? boxReadingImage,
  String? routerReadingImage,
}) =>
    {
      'id': id,
      'ticketNumber': 'JO-$id',
      'firstName': 'Juan',
      'lastName': 'Cruz-$id',
      'contactNumber': '09170000$id',
      'address': '$id Acacia St',
      'barangay': 'Batingan',
      'city': 'Binangonan',
      'planId': 1,
      'planName': 'SwitchLite - P699',
      'status': status,
      if (onsiteStatus != null) 'onsiteStatus': onsiteStatus,
      if (assignedEmail != null) 'assignedEmail': assignedEmail,
      if (dateInstalled != null)
        'dateInstalled': dateInstalled.toUtc().toIso8601String(),
      if (startTimeStamp != null)
        'startTimeStamp': startTimeStamp.toUtc().toIso8601String(),
      if (endTimeStamp != null)
        'endTimeStamp': endTimeStamp.toUtc().toIso8601String(),
      if (modemRouterSN != null) 'modemRouterSN': modemRouterSN,
      if (clientSignature != null) 'clientSignature': clientSignature,
      if (signedContractImage != null)
        'signedContractImage': signedContractImage,
      if (setupImage != null) 'setupImage': setupImage,
      if (boxReadingImage != null) 'boxReadingImage': boxReadingImage,
      if (routerReadingImage != null) 'routerReadingImage': routerReadingImage,
      'addressCoordinates': '14.4700, 121.1950',
      'billingDay': 15,
      'installationFee': 1500,
    };

/*
ServiceOrderDto _soDto(
  int id, {
  String supportStatus = 'Open',
  String? visitStatus = 'Scheduled',
  String? assignedEmail = _techEmail,
  DateTime? startTimestamp,
  DateTime? stopTimestamp,
  String? priorityLevel = 'High',
  String concern = 'No Connection',
  String? visitRemarks,
  String? clientSignature,
  String? image1,
  String? image2,
  String? image3,
  // Gene - Dec, 14, 2026: support optional image4 on _soDto E2E helper
  String? image4,
  String? houseFrontPicture,
}) =>
    ServiceOrderDto(
      id: id,
      accountNumber: 'SO-$id',
      fullName: 'Subscriber $id',
      contactNumber: '09180000$id',
      emailAddress: 'sub$id@example.com',
      address: '$id Fiber Rd',
      barangay: 'Poblacion',
      city: 'Binangonan',
      supportStatus: supportStatus,
      concern: concern,
      priorityLevel: priorityLevel,
      visitStatus: visitStatus,
      visitRemarks: visitRemarks,
      assignedEmail: assignedEmail,
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      clientSignature: clientSignature,
      image1: image1,
      image2: image2,
      image3: image3,
      image4: image4,
      houseFrontPicture: houseFrontPicture,
      addressCoordinates: '14.4710, 121.1960',
    );
*/
// Gene - Dec, 14, 2026: allow seeding connectionRemarks in SO E2E fixture helper
ServiceOrderDto _soDto(
  int id, {
  String supportStatus = 'Open',
  String? visitStatus = 'Scheduled',
  String? assignedEmail = _techEmail,
  DateTime? startTimestamp,
  DateTime? stopTimestamp,
  String? priorityLevel = 'High',
  String concern = 'No Connection',
  // Gene - Dec, 15, 2026: allow seeding repairCategory in _soDto E2E helper
  String? repairCategory,
  String? visitRemarks,
  String? connectionRemarks,
  String? clientSignature,
  String? image1,
  String? image2,
  String? image3,
  // Gene - Dec, 14, 2026: support optional image4 on _soDto E2E helper
  String? image4,
  String? houseFrontPicture,
}) =>
    ServiceOrderDto(
      id: id,
      accountNumber: 'SO-$id',
      fullName: 'Subscriber $id',
      contactNumber: '09180000$id',
      emailAddress: 'sub$id@example.com',
      address: '$id Fiber Rd',
      barangay: 'Poblacion',
      city: 'Binangonan',
      supportStatus: supportStatus,
      concern: concern,
      repairCategory: repairCategory,
      priorityLevel: priorityLevel,
      visitStatus: visitStatus,
      visitRemarks: visitRemarks,
      connectionRemarks: connectionRemarks,
      assignedEmail: assignedEmail,
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      clientSignature: clientSignature,
      image1: image1,
      image2: image2,
      image3: image3,
      image4: image4,
      houseFrontPicture: houseFrontPicture,
      addressCoordinates: '14.4710, 121.1960',
    );

class _UploadedMultipartCapture {
  final int id;
  final Map<String, String> fields;
  final Map<String, String> filenamesByField;
  final Map<String, int> bytesLenByField;

  _UploadedMultipartCapture({
    required this.id,
    required this.fields,
    required this.filenamesByField,
    required this.bytesLenByField,
  });
}

class _QaJobOrdersApi extends JobOrdersApi {
  final Map<int, Map<String, dynamic>> store = {};
  final Map<int, Map<String, dynamic>> imagesStore = {};
  final List<_UploadedMultipartCapture> multipartUploads = [];
  final List<Map<String, dynamic>> jsonUpdates = [];
  /*
  final List<Map<String, dynamic>> createdTimings = [];
  final List<Map<String, dynamic>> updatedTimings = [];
  */
  bool offline = false;
  Completer<void>? holdFirstMultipartUpload;
  int _multipartCount = 0;

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => store
      .values
      .where((r) =>
          (r['status']?.toString().toLowerCase() ?? '') == status.toLowerCase())
      .map((e) => Map<String, dynamic>.from(e))
      .toList();

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async {
    if (offline) {
      throw ApiException(message: 'Network unavailable');
    }
    final targetEmail = assignedEmail?.trim().toLowerCase() ?? '';
    return store.values
        .where((r) {
          final rowStatus = r['status']?.toString().toLowerCase() ?? '';
          final rowEmail =
              r['assignedEmail']?.toString().trim().toLowerCase() ?? '';
          return rowStatus == status.toLowerCase() &&
              (targetEmail.isEmpty || rowEmail == targetEmail);
        })
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async =>
      [];

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async {
    if (offline) throw ApiException(message: 'Network unavailable');
    final row = store[id];
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>?> fetchImages(int id) async {
    if (offline) throw ApiException(message: 'Network unavailable');
    final img = imagesStore[id];
    return img == null ? null : Map<String, dynamic>.from(img);
  }

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    if (offline) throw ApiException(message: 'Network unavailable');
    jsonUpdates.add(Map<String, dynamic>.from(body));
    final existing = Map<String, dynamic>.from(store[id] ?? {'id': id});
    existing.addAll(body);
    store[id] = existing;
  }

  @override
  Future<void> updateMultipart(int id, FormData formData) async {
    _multipartCount++;
    if (_multipartCount == 1 && holdFirstMultipartUpload != null) {
      await holdFirstMultipartUpload!.future;
    }
    if (offline) throw ApiException(message: 'Network unavailable');

    final fields = <String, String>{
      for (final f in formData.fields) f.key: f.value,
    };
    final filenames = <String, String>{};
    final byteLens = <String, int>{};
    final imgPayload =
        Map<String, dynamic>.from(imagesStore[id] ?? <String, dynamic>{});

    const wireToGetImageKey = {
      'SetupImage': 'setupImageFile',
      'RouterReadingImage': 'routerReadingImageFile',
      'SignedContractImage': 'signedContractImageFile',
      'ClientSignature': 'clientSignatureFile',
      'BoxReadingImage': 'boxReadingImageFile',
      'PortLabelImage': 'portLabelImageFile',
      // Gene - Dec, 15, 2026: support SpeedtestImage in mock JO GetJobOrderImage handler
      'SpeedtestImage': 'speedtestImageFile',
      'HouseFront': 'houseFrontFile',
    };

    for (final fileEntry in formData.files) {
      final key = fileEntry.key;
      final mf = fileEntry.value;
      filenames[key] = mf.filename ?? '';
      byteLens[key] = mf.length;
      final getKey = wireToGetImageKey[key];
      if (getKey != null && mf.length > 0) {
        final isPng = (mf.filename ?? '').toLowerCase().endsWith('.png');
        imgPayload[getKey] = {
          'fileContents': _validJpegBase64,
          'contentType': isPng ? 'image/png' : 'image/jpeg',
          'fileDownloadName': mf.filename ?? '$key.jpg',
        };
      }
    }
    imagesStore[id] = imgPayload;

    final existing = Map<String, dynamic>.from(store[id] ?? {'id': id});
    if (fields['status'] != null) existing['status'] = fields['status'];
    if (fields['onsiteStatus'] != null) {
      existing['onsiteStatus'] = fields['onsiteStatus'];
    }
    if (fields['modemRouterSN'] != null) {
      existing['modemRouterSN'] = fields['modemRouterSN'];
    }
    if (fields['startTimeStamp'] != null) {
      existing['startTimeStamp'] = fields['startTimeStamp'];
    }
    if (fields['endTimeStamp'] != null) {
      existing['endTimeStamp'] = fields['endTimeStamp'];
    }
    if (fields['duration'] != null) existing['duration'] = fields['duration'];
    if (fields['assignedEmail'] != null) {
      existing['assignedEmail'] = fields['assignedEmail'];
    }
    store[id] = existing;

    multipartUploads.add(
      _UploadedMultipartCapture(
        id: id,
        fields: fields,
        filenamesByField: filenames,
        bytesLenByField: byteLens,
      ),
    );
  }

  /*
  @override
  Future<void> createTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    DateTime? endTime,
    String? idempotencyKey,
  }) async {
    if (offline) throw ApiException(message: 'Network unavailable');
    createdTimings.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
    });
  }

  @override
  Future<void> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {
    if (offline) throw ApiException(message: 'Network unavailable');
    updatedTimings.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
      'endTime': endTime,
    });
  }
  */
  // Gene - Dec, 13, 2026: legacy timing overrides removed after Work Clocks v2 migration
}

class _RecordedSoHttpPut {
  final Uri uri;
  final Map<String, dynamic> queryParameters;
  final String rawMultipartBody;

  _RecordedSoHttpPut({
    required this.uri,
    required this.queryParameters,
    required this.rawMultipartBody,
  });
}

class _MockSoHttpAdapter implements HttpClientAdapter {
  final List<ServiceOrderDto> remoteOrders = [];
  final Map<int, Map<String, dynamic>> remoteImages = {};
  final List<_RecordedSoHttpPut> recordedPuts = [];
  // Gene - Nov, 30, 2026: Record createtiming / updatetiming endpoints hit by ServiceOrdersApi.
  /*
  final List<String> recordedTimingPaths = [];
  */

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    ResponseBody jsonResp(dynamic payload, {int statusCode = 200}) =>
        ResponseBody.fromString(
          jsonEncode(payload),
          statusCode,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );

    if (options.method == 'GET' && path.endsWith('/ServiceOrders')) {
      return jsonResp(remoteOrders.map((e) => e.toJson()).toList());
    }
    final imgMatch =
        RegExp(r'/ServiceOrders/(\d+)/GetServiceOrderImage$').firstMatch(path);
    if (options.method == 'GET' && imgMatch != null) {
      final id = int.parse(imgMatch.group(1)!);
      final img = remoteImages[id];
      if (img == null) return jsonResp({}, statusCode: 404);
      return jsonResp(img);
    }
    final byIdMatch = RegExp(r'/ServiceOrders/(\d+)$').firstMatch(path);
    if (options.method == 'GET' && byIdMatch != null) {
      final id = int.parse(byIdMatch.group(1)!);
      final found = remoteOrders.where((o) => o.id == id).firstOrNull;
      if (found == null) return jsonResp({}, statusCode: 404);
      return jsonResp(found.toJson());
    }
    if (options.method == 'PUT' && byIdMatch != null) {
      final id = int.parse(byIdMatch.group(1)!);
      final builder = BytesBuilder(copy: false);
      if (requestStream != null) {
        await for (final chunk in requestStream) {
          builder.add(chunk);
        }
      }
      final rawBody = utf8.decode(builder.takeBytes(), allowMalformed: true);
      recordedPuts.add(
        _RecordedSoHttpPut(
          uri: options.uri,
          queryParameters: Map<String, dynamic>.from(options.queryParameters),
          rawMultipartBody: rawBody,
        ),
      );
      remoteImages[id] = {
        'clientSignatureFile': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/png',
          'fileDownloadName': 'clientsignature.png',
        },
        'image1File': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/jpeg',
          'fileDownloadName': 'image1.jpg',
        },
        'image2File': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/jpeg',
          'fileDownloadName': 'image2.jpg',
        },
        'image3File': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/jpeg',
          'fileDownloadName': 'image3.jpg',
        },
        // Gene - Dec, 14, 2026: include image4File on mock server image map
        'image4File': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/jpeg',
          'fileDownloadName': 'image4.jpg',
        },
        'houseFrontPictureFile': {
          'fileContents': _validJpegBase64,
          'contentType': 'image/jpeg',
          'fileDownloadName': 'housefrontpicture.jpg',
        },
      };
      final idx = remoteOrders.indexWhere((o) => o.id == id);
      if (idx >= 0) {
        remoteOrders[idx] = remoteOrders[idx].copyWith(
          visitStatus: options.queryParameters['VisitStatus']?.toString() ??
              remoteOrders[idx].visitStatus,
          supportStatus: options.queryParameters['SupportStatus']?.toString() ??
              remoteOrders[idx].supportStatus,
          startTimestamp: DateTime.tryParse(
                options.queryParameters['StartTimestamp']?.toString() ?? '',
              ) ??
              remoteOrders[idx].startTimestamp,
          stopTimestamp: DateTime.tryParse(
                options.queryParameters['StopTimestamp']?.toString() ?? '',
              ) ??
              remoteOrders[idx].stopTimestamp,
        );
      }
      return jsonResp({'ok': true});
    }
    /*
    if (path.endsWith('/createtiming') || path.endsWith('/updatetiming')) {
      recordedTimingPaths.add(path);
      return jsonResp({'ok': true});
    }
    */
    if (path.endsWith('/Plans') ||
        path.endsWith('/RouterModels') ||
        path.endsWith('/LCPNapLocations') ||
        path.endsWith('/Inventory') ||
        path.endsWith('/Users')) {
      return jsonResp([]);
    }
    return jsonResp([]);
  }
}

class _DelayedSoApi extends ServiceOrdersApi {
  final Map<int, ServiceOrderDto> remoteOrders = {};
  final List<Map<String, dynamic>> pushedPayloads = [];
  /*
  // Gene - Nov, 30, 2026: Track updateTiming calls for online reschedule/completion timing parity tests.
  final List<Map<String, dynamic>> updatedTimings = [];
  */
  bool offline = false;
  Completer<void>? holdFirstUpdate;
  int _updateCount = 0;

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async {
    if (offline) throw ApiException(message: 'Offline');
    return remoteOrders.values.toList();
  }

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async {
    if (offline) throw ApiException(message: 'Offline');
    return remoteOrders[id];
  }

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async => null;

  /*
  @override
  Future<bool> createTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    DateTime? endTime,
    String? idempotencyKey,
  }) async =>
      !offline;

  @override
  Future<bool> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {
    if (offline) return false;
    updatedTimings.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
      'endTime': endTime,
      'idempotencyKey': idempotencyKey,
    });
    return true;
  }
  */
  // Gene - Dec, 13, 2026: legacy timing overrides removed after Work Clocks v2 migration

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    _updateCount++;
    if (_updateCount == 1 && holdFirstUpdate != null) {
      await holdFirstUpdate!.future;
    }
    if (offline) throw ApiException(message: 'Offline');
    pushedPayloads.add(Map<String, dynamic>.from(payload));
    final prev = remoteOrders[id];
    if (prev != null) {
      remoteOrders[id] = prev.copyWith(
        visitStatus: payload['visitStatus']?.toString() ?? prev.visitStatus,
        supportStatus:
            payload['supportStatus']?.toString() ?? prev.supportStatus,
        visitRemarks: payload['visitRemarks']?.toString() ?? prev.visitRemarks,
      );
    }
    return true;
  }
}

class _CapturedGatewayUpload {
  final String method;
  final String path;
  final String rawMultipartBody;

  _CapturedGatewayUpload({
    required this.method,
    required this.path,
    required this.rawMultipartBody,
  });
}

class _MockGatewayAdapter implements HttpClientAdapter {
  final List<_CapturedGatewayUpload> uploads = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final builder = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
    }
    final raw = utf8.decode(builder.takeBytes(), allowMalformed: true);
    uploads.add(
      _CapturedGatewayUpload(
        method: options.method,
        path: options.path,
        rawMultipartBody: raw,
      ),
    );
    return ResponseBody.fromString(
      jsonEncode({'ok': true}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Widget _wrapScreen(
  Widget child, {
  ThemeData? theme,
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: theme ?? AppTheme.lightTheme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner!,
      ),
      home: child,
    );

Future<void> _pumpFrames(
  WidgetTester tester, {
  int count = 6,
  Duration step = const Duration(milliseconds: 40),
}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(step);
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxIterations = 100,
  String? reason,
}) async {
  for (var i = 0; i < maxIterations && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(predicate(), isTrue,
      reason: reason ?? 'Timed out waiting for condition');
}

Future<void> _ensureFinderVisible(
  WidgetTester tester,
  Finder finder, {
  double alignment = 0.4,
}) async {
  if (finder.evaluate().isEmpty) {
    final verticalScrollables = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    final scrollableFinder = verticalScrollables.evaluate().isNotEmpty
        ? verticalScrollables.first
        : find.byType(Scrollable).first;
    for (var i = 0; i < 25 && finder.evaluate().isEmpty; i++) {
      await tester.drag(scrollableFinder, const Offset(0, -350));
      await _pumpFrames(tester, count: 2);
    }
    for (var i = 0; i < 25 && finder.evaluate().isEmpty; i++) {
      await tester.drag(scrollableFinder, const Offset(0, 350));
      await _pumpFrames(tester, count: 2);
    }
  }
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: alignment,
  );
  await _pumpFrames(tester, count: 4);
}

Future<void> _captureTilePhoto(
  WidgetTester tester,
  Finder tileFinder,
) async {
  await _ensureFinderVisible(tester, tileFinder, alignment: 0.35);
  await tester.tap(tileFinder);
  await _pumpFrames(tester, count: 6);
  final camAction = find.text('Take photo with GPS');
  final retakeAction = find.text('Retake photo');
  if (camAction.evaluate().isNotEmpty) {
    await tester.tap(camAction);
  } else {
    await tester.tap(retakeAction);
  }
  await _pumpFrames(tester, count: 6);
}

Future<void> _unlockAndDrawSignature(
  WidgetTester tester, {
  required ValueKey<String> unlockKey,
  required ValueKey<String> lockKey,
}) async {
  await _ensureFinderVisible(tester, find.byKey(unlockKey), alignment: 0.4);
  await tester.tap(find.byKey(unlockKey));
  await _pumpFrames(tester, count: 6);

  final padFinder = find.byType(SignaturePad);
  await _ensureFinderVisible(tester, padFinder, alignment: 0.5);
  await tester.drag(padFinder, const Offset(80, 18));
  await _pumpFrames(tester, count: 4);

  final lockFinder = find.byKey(lockKey);
  await _ensureFinderVisible(tester, lockFinder, alignment: 0.4);
  await tester.tap(lockFinder);
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await _pumpFrames(tester, count: 6);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocationService origLocation;
  late HttpClientAdapter origApiAdapter;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('jo_so_e2e_qa_');
    FlutterSecureStorage.setMockInitialValues({});
    DraftStorageService.instance.resetForTesting(baseDir: tempDir);
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(tempDir);
    ApiClient.blockNetworkForTesting = true;
    origApiAdapter = ApiClient.instance.dio.httpClientAdapter;
    origLocation = LocationService.instance;
    LocationService.instance = _FixedLocationService(
      GeoPosition(
        latitude: 14.4705,
        longitude: 121.1955,
        timestamp: DateTime(2026, 11, 30),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 1,
        heading: 0,
        headingAccuracy: 1,
        speed: 0,
        speedAccuracy: 0,
      ),
    );
  });

  tearDown(() async {
    ApiClient.instance.dio.httpClientAdapter = origApiAdapter;
    ApiClient.blockNetworkForTesting = true;
    LocationService.instance = origLocation;
    NetworkConnectivityService.resetInstance();
    PhotoStorageService.instance.setDirectoryForTesting(null);
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(null);
    DraftStorageService.instance.resetForTesting();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test(
      '(a) JO & SO filtering parity: scopes to assignedEmail case-insensitively and separates Scheduled vs Inprogress/History',
      () async {
    final db = AppDatabase.forTesting();
    final joApi = _QaJobOrdersApi()
      ..store.addAll({
        101: _joJson(101, status: 'Scheduled', assignedEmail: _techEmail),
        102: _joJson(102,
            status: 'Scheduled', assignedEmail: 'TECH@EXAMPLE.COM'),
        103: _joJson(103, status: 'Scheduled', assignedEmail: _otherEmail),
        104: _joJson(104, status: 'Inprogress', assignedEmail: _techEmail),
        105: _joJson(
          105,
          status: 'Completed',
          onsiteStatus: 'Done',
          assignedEmail: _techEmail,
          dateInstalled: DateTime(2026, 11, 30),
        ),
        106: _joJson(
          106,
          status: 'Activated',
          assignedEmail: _otherEmail,
          dateInstalled: DateTime(2026, 11, 30),
        ),
      });
    final soApi = _DelayedSoApi()
      ..remoteOrders.addAll({
        201: _soDto(201,
            supportStatus: 'Resolved',
            visitStatus: 'Scheduled',
            assignedEmail: _techEmail),
        202: _soDto(202,
            supportStatus: 'For Visit',
            visitStatus: 'Scheduled',
            assignedEmail: 'TECH@EXAMPLE.COM'),
        203: _soDto(203,
            supportStatus: 'For Visit',
            visitStatus: 'Scheduled',
            assignedEmail: _otherEmail),
        204: _soDto(204,
            supportStatus: 'Resolved',
            visitStatus: 'Done',
            assignedEmail: _techEmail),
        205: _soDto(205,
            supportStatus: 'Closed',
            visitStatus: 'Failed',
            assignedEmail: _techEmail),
        206: _soDto(206,
            supportStatus: 'Open',
            visitStatus: 'Rescheduled',
            assignedEmail: _techEmail),
        207: _soDto(207,
            supportStatus: 'For Visit',
            visitStatus: 'In Progress',
            assignedEmail: _techEmail),
        208: _soDto(208,
            supportStatus: 'Resolved', visitStatus: 'Done', assignedEmail: ''),
      });

    final repo = JobRepository(db.jobOrdersDao, api: joApi);
    final joSignals = JobsSignals(repo);
    final soSignals =
        ServiceOrdersSignals(api: soApi, dao: db.serviceOrdersDao);

    try {
      joSignals.setTechnicianEmail(_techEmail);
      soSignals.setTechnicianEmail(_techEmail);

      await joSignals.fetchRemote();
      await soSignals.fetchRemote();
      await _waitUntil(() =>
          joSignals.allJobs.value.isNotEmpty &&
          soSignals.allOrders.value.isNotEmpty);

      expect(
        joSignals.filteredJobs.value.map((j) => j.id).toSet(),
        {101, 102},
        reason:
            'Active JO queue excludes foreign emails, Inprogress, and Completed rows',
      );
      expect(joSignals.scheduledCount.value, 2);
      expect(
        joSignals.historyJobs.value.map((j) => j.id).toSet(),
        {105},
        reason: 'JO history includes only assigned Completed/Activated rows',
      );

      // Gene - Nov, 30, 2026: Verify Scheduled + Resolved SO (#201) stays actionable while In Progress/triage (#207), foreign (#203), and Done/Failed (#204,#205) are excluded.
      expect(soApi.remoteOrders[201]!.isScheduled, isTrue);
      expect(soApi.remoteOrders[201]!.isOpen, isTrue);
      expect(soApi.remoteOrders[201]!.canWork, isTrue);
      expect(soApi.remoteOrders[201]!.isHistory, isFalse);

      expect(soApi.remoteOrders[207]!.isOpen, isFalse);
      expect(soApi.remoteOrders[207]!.isScheduled, isFalse);
      expect(soApi.remoteOrders[207]!.isHistory, isFalse);

      expect(
        soSignals.filteredOrders.value.map((o) => o.id).toSet(),
        {201, 202},
        reason:
            'Active SO queue shows assigned Scheduled (even if Resolved) only, excluding Rescheduled, foreign, In Progress, Done/Failed',
      );
      expect(soSignals.rescheduledCount.value, 1);
      expect(soApi.remoteOrders[206]!.isRescheduled, isTrue);
      expect(soApi.remoteOrders[206]!.isOpen, isFalse);
      expect(soApi.remoteOrders[206]!.isHistory, isFalse);
      expect(soSignals.scheduledCount.value, 2);
      expect(
        soSignals.allCompletedOrders.value.map((o) => o.id).toSet(),
        {204, 205},
        reason:
            'Terminal Done and Failed SOs live in Finished History (excluding In Progress #207 and Scheduled+Resolved #201)',
      );
      final historyPage = await soSignals.getHistoryOrdersPage(
        technicianEmail: _techEmail,
      );
      expect(
        historyPage.map((o) => o.id).toSet(),
        {204, 205},
        reason:
            'SQL history query excludes visit_status=Scheduled (#201) and unassigned emails (#208)',
      );
    } finally {
      await joSignals.dispose();
      soSignals.dispose();
      await db.close();
    }
  });

  testWidgets(
      '(b) JO Online E2E: Start -> CreateReportScreen (4 photos + PNG signature) -> coalesced Save + Complete -> timing + disk cache invalidation + JobSitePhotosCard',
      (tester) async {
    final db = AppDatabase.forTesting();
    final joApi = _QaJobOrdersApi()
      ..store[1001] =
          _joJson(1001, status: 'Scheduled', assignedEmail: _techEmail);
    final holdUpload = Completer<void>();
    joApi.holdFirstMultipartUpload = holdUpload;

    final repo = JobRepository(
      db.jobOrdersDao,
      api: joApi,
      timingHistory: db.workTimingHistoryDao,
    );
    final joSignals = JobsSignals(repo)..setTechnicianEmail(_techEmail);

    try {
      await tester.runAsync(() async {
        await joSignals.fetchRemote();
        await _waitUntil(() => joSignals.allJobs.value.isNotEmpty);
        // Seed stale empty disk cache before report save & completion.
        await RemotePhotoCacheService.instance
            .writeCachedJson('job_orders', 1001, {});
        final startErr = await joSignals.startJob(
          joSignals.allJobs.value.single,
          techId: 'tech-1',
        );
        expect(startErr, isNull);
        await _waitUntil(
          () => joSignals.allJobs.value.single.isTimingInProgress,
        );
      });

      final activeJob = joSignals.allJobs.value.single;
      final rep = ReportSignals()..setJobOrder(activeJob);
      /*
      rep.routerSerial.value = 'ONT-QA-1001';
      */
      // Gene - Dec, 18, 2026: set explicit LCP, NAP, Port, and routerModel before Save report (no hardcoded defaults)
      rep
        ..lcp.value = 'LCP 01'
        ..nap.value = 'NAP-01'
        ..napPort.value = 'PORT 001'
        ..routerModel.value = 'Huawei 5v5'
        ..routerSerial.value = 'ONT-QA-1001';
      var reported = false;

      await tester.pumpWidget(
        _wrapScreen(
          CreateReportScreen(
            jobsSignals: joSignals,
            reportSignals: rep,
            pickImage: (_) async => _validJpegDataUrl,
            scanBarcode: (_) async => 'ONT-QA-1001',
            onReportSubmitted: () => reported = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Attach all 4 JobPhoto.reportPhotos via tiles & draw PNG signature.
      for (final photo in JobPhoto.reportPhotos) {
        await _captureTilePhoto(tester, find.byKey(ValueKey(photo)));
      }
      await _unlockAndDrawSignature(
        tester,
        unlockKey: const ValueKey('unlock_signature_pad_button'),
        lockKey: const ValueKey('lock_signature_pad_button'),
      );

      /*
      expect(rep.attachedPhotoCount.value, 4);
      */
      /*
      // Gene - Dec, 14, 2026: reportPhotos has 3 slots after dropping Signed Contract
      expect(rep.attachedPhotoCount.value, 3);
      */
      // Gene - Dec, 18, 2026: reportPhotos has 4 slots after removing Speed Test
      expect(rep.attachedPhotoCount.value, 4);
      expect(rep.hasSignature.value, isTrue);

      // Save report -> triggers first in-flight multipart upload held by holdUpload.
      final saveBtn = find.text('Save report');
      await tester.tap(saveBtn);
      await tester.pump();
      for (var i = 0;
          i < 60 && (!repo.syncWorker.isSyncing.value || !reported);
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      final snackTexts = find
          .descendant(of: find.byType(SnackBar), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      expect(
        repo.syncWorker.isSyncing.value,
        isTrue,
        reason:
            'Expected Save report to trigger syncWorker upload; reported=$reported, '
            'submitting=${rep.isSubmitting.value}, msg=${rep.submissionMessage.value}, '
            'unlocked=${rep.selectedJobOrder.value?.isWorkUnlocked}, '
            'serial=${rep.routerSerial.value}, hasSig=${rep.hasSignature.value}, '
            'snackBars=$snackTexts',
      );

      expect(reported, isTrue);

      // Complete job immediately while first upload is still in flight.
      late Future<SyncResult?> completeFuture;
      await tester.runAsync(() async {
        final current = (await db.jobOrdersDao.getJobById(1001))!;
        completeFuture = joSignals.completeJob(current);
        // Let completeJob persist 'Completed' locally before releasing upload #1.
        await _waitUntil(
          () async =>
              (await db.jobOrdersDao.getJobById(1001))?.status == 'Completed',
        );
      });

      var completeDone = false;
      SyncResult? completeRes;
      unawaited(completeFuture.then((res) {
        completeRes = res;
        completeDone = true;
      }));
      holdUpload.complete();

      await _pumpUntil(
        tester,
        () =>
            completeDone &&
            !repo.syncWorker.isSyncing.value &&
            joApi.store[1001]?['status'] == 'Completed' &&
            joApi.multipartUploads.length >= 2,
        reason: 'Expected coalesced upload #2 to complete; done=$completeDone, '
            'uploads=${joApi.multipartUploads.length}, '
            'storeStatus=${joApi.store[1001]?['status']}, '
            'isSyncing=${repo.syncWorker.isSyncing.value}',
      );
      expect(completeRes?.message, isNot('Sync already in progress'));

      final finalUpload = joApi.multipartUploads.last;
      /*
      for (final wireKey in const [
        'SignedContractImage',
        'SetupImage',
        'BoxReadingImage',
        'RouterReadingImage',
        'ClientSignature',
      ]) {
        expect(finalUpload.bytesLenByField[wireKey], greaterThan(0),
            reason:
                '$wireKey must be present in final coalesced multipart upload');
      }
      */
      /*
      // Gene - Dec, 14, 2026: verify SignedContractImage is omitted while the 3 report photos and signature upload
      for (final wireKey in const [
        'SetupImage',
        'BoxReadingImage',
        'RouterReadingImage',
        'ClientSignature',
      ]) {
      */
      // Gene - Dec, 18, 2026: verify PortLabelImage and the 3 report photos upload while SpeedtestImage & SignedContractImage are omitted
      for (final wireKey in const [
        'SetupImage',
        'BoxReadingImage',
        'RouterReadingImage',
        'PortLabelImage',
        'ClientSignature',
      ]) {
        expect(finalUpload.bytesLenByField[wireKey], greaterThan(0),
            reason:
                '$wireKey must be present in final coalesced multipart upload');
      }
      expect(finalUpload.bytesLenByField['SpeedtestImage'], isNull);
      expect(finalUpload.bytesLenByField['SignedContractImage'], isNull);
      expect(finalUpload.filenamesByField['ClientSignature'], endsWith('.png'));
      expect(finalUpload.fields['status'], 'Completed');
      expect(finalUpload.fields['onsiteStatus'], 'Done');

      final completedRow =
          await tester.runAsync(() => db.jobOrdersDao.getJobById(1001));
      expect(completedRow!.status, 'Completed');
      expect(completedRow.isSynced, isTrue);
      /*
      expect(completedRow.startTimeStamp, isNotNull);
      expect(completedRow.endTimeStamp, isNotNull);
      expect(completedRow.endTimeStamp!.isAfter(completedRow.startTimeStamp!),
          isTrue);
      expect(finalUpload.fields['duration'], isNotNull);

      final historyEntries = await tester.runAsync(
        () => db.workTimingHistoryDao.getByOrder(
          orderType: 'JOB_ORDER',
          orderId: 1001,
        ),
      );
      expect(historyEntries!.any((e) => e.endTime != null), isTrue);
      */
      // Gene - Dec, 13, 2026: verify v2 work_clock_sessions completion without mutating job_orders timing columns
      final joClockSessions = await tester.runAsync(
        () => db.workClockSessionsDao.getOrderSessions(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 1001,
        ),
      );
      expect(joClockSessions, hasLength(1));
      expect(joClockSessions!.single.status, WorkClockStatus.completed);
      expect(joClockSessions.single.stoppedAtUtc, isNotNull);
      expect(joClockSessions.single.pauseReason, 'Completed');

      // Disk cache must have been invalidated after sync and JobSitePhotosCard reloads fresh photos.
      await tester.pumpWidget(
        _wrapScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: JobSitePhotosCard(
                job: completedRow,
                jobsSignals: joSignals,
              ),
            ),
          ),
        ),
      );
      /*
      await _pumpUntil(
        tester,
        () => find.text('5 / 6').evaluate().isNotEmpty,
        reason: 'Expected JobSitePhotosCard to render 5 / 6 photos',
      );
      expect(find.text('5 / 6'), findsOneWidget);
      */
      /*
      // Gene - Dec, 14, 2026: expect 4 of 6 gallery slots (3 report photos + signature)
      await _pumpUntil(
        tester,
        () => find.text('4 / 6').evaluate().isNotEmpty,
        reason: 'Expected JobSitePhotosCard to render 4 / 6 photos',
      );
      expect(find.text('4 / 6'), findsOneWidget);
      */
      // Gene - Dec, 18, 2026: expect 5 of 8 gallery slots (Setup, Box, Router, Port Label, Signature; no Speed Test)
      await _pumpUntil(
        tester,
        () => find.text('5 / 8').evaluate().isNotEmpty,
        reason: 'Expected JobSitePhotosCard to render 5 / 8 photos',
      );
      expect(find.text('5 / 8'), findsOneWidget);

      // Also verify HouseFront and PortLabelImage multipart serialization on DTO.
      final fullMediaDto = JobOrderDto(
        id: 1099,
        ticketNumber: 'JO-1099',
        customerName: 'Media Check',
        address: '10 Fiber Ave',
        status: 'Scheduled',
        signedContractImage: _validJpegDataUrl,
        setupImage: _validJpegDataUrl,
        boxReadingImage: _validJpegDataUrl,
        routerReadingImage: _validJpegDataUrl,
        houseFront: _validJpegDataUrl,
        portLabelImage: _validJpegDataUrl,
        clientSignature: _validPngDataUrl,
      );
      final fullForm = await tester.runAsync(fullMediaDto.toMultipartFormData);
      final fullKeys = fullForm!.files.map((e) => e.key).toSet();
      expect(
        fullKeys,
        containsAll([
          'SignedContractImage',
          'SetupImage',
          'BoxReadingImage',
          'RouterReadingImage',
          'HouseFront',
          'PortLabelImage',
          'ClientSignature',
        ]),
      );
    } finally {
      if (!holdUpload.isCompleted) {
        holdUpload.complete();
      }
      await tester.runAsync(() async {
        await joSignals.dispose();
        await db.close();
      });
    }
  });

  testWidgets(
      '(c) JO Offline -> Online E2E: REST connectivity restore auto-syncs all 4 photos + PNG signature + Completed + invalidates disk photo cache',
      (tester) async {
    final db = AppDatabase.forTesting();
    final joApi = _QaJobOrdersApi()
      ..store[1002] =
          _joJson(1002, status: 'Scheduled', assignedEmail: _techEmail);

    final repo = JobRepository(
      db.jobOrdersDao,
      api: joApi,
      timingHistory: db.workTimingHistoryDao,
    );
    final joSignals = JobsSignals(repo)..setTechnicianEmail(_techEmail);

    StreamController<List<ConnectivityResult>>? osConnController;
    void Function()? connSub;

    try {
      await tester.runAsync(() async {
        osConnController =
            StreamController<List<ConnectivityResult>>.broadcast();
        NetworkConnectivityService.resetInstance();
        NetworkConnectivityService.instance.initialize(
          initialConnected: false,
          osConnectivityStream: osConnController!.stream,
        );
        connSub = NetworkConnectivityService.instance.addOnlineListener(() {
          unawaited(repo.syncWorker.syncPendingJobs());
        });

        // Seed empty disk photo cache before going offline.
        await joSignals.fetchRemote();
        await _waitUntil(() => joSignals.allJobs.value.isNotEmpty);
        await RemotePhotoCacheService.instance
            .writeCachedJson('job_orders', 1002, {});

        // Go offline and complete JO with all 4 photos + PNG signature.
        joApi.offline = true;
        await joSignals.startJob(
          joSignals.allJobs.value.single,
          techId: 'tech-1',
        );
        await _waitUntil(
            () => joSignals.allJobs.value.single.isTimingInProgress);

        /*
        await repo.saveCompletionReport(
          id: 1002,
          onsiteStatus: 'Done',
          onsiteRemarks: 'Offline install',
          opticalPower: -18.2,
          modemRouterSN: 'ONT-OFF-1002',
          routerModel: 'Huawei 5v5',
          nap: 'NAP-01',
          signedContractImage: _validJpegDataUrl,
          setupImage: _validJpegDataUrl,
          boxReadingImage: _validJpegDataUrl,
          routerReadingImage: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        );
        */
        // Gene - Dec, 14, 2026: include required LCP, port, VLAN, and connection type in offline report save
        await repo.saveCompletionReport(
          id: 1002,
          onsiteStatus: 'Done',
          onsiteRemarks: 'Offline install',
          opticalPower: -18.2,
          modemRouterSN: 'ONT-OFF-1002',
          routerModel: 'Huawei 5v5',
          lcp: 'LCP 001',
          nap: 'NAP-01',
          port: 'PORT 001',
          vlan: 'VLAN 100',
          connectionType: 'PPPoE',
          signedContractImage: _validJpegDataUrl,
          setupImage: _validJpegDataUrl,
          boxReadingImage: _validJpegDataUrl,
          routerReadingImage: _validJpegDataUrl,
          // Gene - Dec, 15, 2026: include Port Label and Speed Test in offline->online E2E sync
          portLabelImage: _validJpegDataUrl,
          speedtestImage: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        );

        final current = (await db.jobOrdersDao.getJobById(1002))!;
        final res = await joSignals.completeJob(current);
        expect(res?.success, isFalse);
        /*
        expect(joSignals.unsyncedCount.value, 1);
        */
        // Gene - Dec, 12, 2026: wait for PowerSync watch throttle to push the unsynced row before checking unsyncedCount
        await _waitUntil(() => joSignals.unsyncedCount.value == 1);
        expect(joSignals.unsyncedCount.value, 1);

        final staleDisk = await RemotePhotoCacheService.instance
            .readCachedJson('job_orders', 1002);
        expect(staleDisk, isNull,
            reason:
                'Saving completion report must evict stale empty disk photo cache');

        // Restore server & OS Wi-Fi connectivity -> REST listener flushes queue.
        joApi.offline = false;
        osConnController!.add([ConnectivityResult.wifi]);
        await _waitUntil(
          () =>
              joSignals.unsyncedCount.value == 0 &&
              joApi.multipartUploads.isNotEmpty,
        );
      });

      final uploaded = joApi.multipartUploads.last;
      expect(uploaded.fields['status'], 'Completed');
      expect(uploaded.filenamesByField['ClientSignature'], endsWith('.png'));
      expect(
          uploaded.bytesLenByField.keys,
          containsAll([
            'SignedContractImage',
            'SetupImage',
            'BoxReadingImage',
            'RouterReadingImage',
            'PortLabelImage',
            'SpeedtestImage',
            'ClientSignature',
          ]));

      final syncedJob =
          (await tester.runAsync(() => db.jobOrdersDao.getJobById(1002)))!;
      await tester.pumpWidget(
        _wrapScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: JobSitePhotosCard(
                job: syncedJob,
                jobsSignals: joSignals,
              ),
            ),
          ),
        ),
      );
      /*
      await _pumpUntil(
        tester,
        () => find.text('5 / 6').evaluate().isNotEmpty,
        reason: 'Expected JobSitePhotosCard to render 5 / 6 photos',
      );
      expect(find.text('5 / 6'), findsOneWidget);
      */
      await _pumpUntil(
        tester,
        () => find.text('7 / 8').evaluate().isNotEmpty,
        reason: 'Expected JobSitePhotosCard to render 7 / 8 photos',
      );
      expect(find.text('7 / 8'), findsOneWidget);
    } finally {
      await tester.runAsync(() async {
        connSub?.call();
        await osConnController?.close();
        await joSignals.dispose();
        await db.close();
      });
    }
  });

  testWidgets(
      '(d) SO Online E2E: ServiceOrderDetailScreen attaches all 4 photos + PNG signature -> Done -> ServiceOrdersApi wire multipart PUT + Finished History + 5/5 card',
      (tester) async {
    final mockHttp = _MockSoHttpAdapter();
    ApiClient.blockNetworkForTesting = false;
    ApiClient.instance.dio.httpClientAdapter = mockHttp;

    final start = DateTime(2026, 11, 30, 8, 0).toUtc();
    mockHttp.remoteOrders.add(
      /*
      _soDto(
        2001,
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: _techEmail,
        startTimestamp: start,
      ),
      */
      /*
      // Gene - Dec, 14, 2026: fill required remarks fields for Done SO online E2E test
      _soDto(
        2001,
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: _techEmail,
        visitRemarks: 'Restored fiber connection',
        connectionRemarks: 'Rx -18.5 dBm',
        startTimestamp: start,
      ),
      */
      // Gene - Dec, 15, 2026: provide repairCategory explicitly since Repair Category starts blank when unset
      _soDto(
        2001,
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: _techEmail,
        repairCategory: 'Resplice',
        visitRemarks: 'Restored fiber connection',
        connectionRemarks: 'Rx -18.5 dBm',
        startTimestamp: start,
      ),
    );

    final db = AppDatabase.forTesting();
    final prevAuthUser = AuthSignals.instance.currentUser.value;
    AuthSignals.instance.currentUser.value = UserModel(
      id: 7,
      username: 'tech7',
      fname: 'Tech',
      lname: 'Seven',
      email: _techEmail,
    );
    final soApi = ServiceOrdersApi(ApiClient.instance);
    final soSignals = ServiceOrdersSignals(
      api: soApi,
      dao: db.serviceOrdersDao,
      timingHistory: db.workTimingHistoryDao,
    )..setTechnicianEmail(_techEmail);

    try {
      await tester.runAsync(() async {
        await db.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 2001,
          userId: 7,
        );
        await soSignals.fetchRemote();
        await _waitUntil(() => soSignals.allOrders.value.isNotEmpty);
      });

      await tester.pumpWidget(
        _wrapScreen(
          Builder(
            builder: (navCtx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open_so_detail_btn'),
                  onPressed: () {
                    Navigator.of(navCtx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ServiceOrderDetailScreen(
                          orderId: 2001,
                          signals: soSignals,
                          pickImage: (_) async => _validJpegDataUrl,
                          scanBarcode: (_) async => 'NEW-SN-2001',
                        ),
                      ),
                    );
                  },
                  child: const Text('Open SO'),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const ValueKey('open_so_detail_btn')));
      await _pumpFrames(tester, count: 10);

      /*
      for (final keyStr in const [
        'service_order_photo_tile_1',
        'service_order_photo_tile_2',
        'service_order_photo_tile_3',
        'service_order_photo_tile_house_front',
      ]) {
      */
      // Gene - Dec, 14, 2026: capture all 5 SO photo tiles including tile_4 Speed Test
      for (final keyStr in const [
        'service_order_photo_tile_2',
        'service_order_photo_tile_3',
        'service_order_photo_tile_1',
        'service_order_photo_tile_4',
        'service_order_photo_tile_house_front',
      ]) {
        expect(
          find.byType(ServiceOrderDetailScreen),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('service_order_timing_lock_banner')),
          findsNothing,
          reason:
              'Order 2001 should be work-unlocked; allOrders=${soSignals.allOrders.value.map((o) => '${o.id}:${o.startTimestamp}/${o.stopTimestamp}/unlocked=${o.isWorkUnlocked}').toList()}',
        );
        await _ensureFinderVisible(tester, find.byKey(ValueKey(keyStr)));
        await tester.tap(find.byKey(ValueKey(keyStr)));
        await _pumpFrames(tester, count: 6);
        final camAction = find.text('Take photo with GPS');
        final retakeAction = find.text('Retake photo');
        if (camAction.evaluate().isNotEmpty) {
          await tester.tap(camAction);
        } else {
          await tester.tap(retakeAction);
        }
        await _pumpFrames(tester, count: 6);
      }

      await _unlockAndDrawSignature(
        tester,
        unlockKey: const ValueKey('service_order_unlock_signature_button'),
        lockKey: const ValueKey('service_order_lock_signature_button'),
      );

      /*
      final doneChip =
          find.byKey(const ValueKey('service_order_visit_status_done'));
      await _ensureFinderVisible(tester, doneChip, alignment: 0.4);
      await tester.tap(doneChip);
      await _pumpFrames(tester, count: 4);
      */
      // Gene - Dec, 15, 2026: Visit Status chips are removed and Complete service order submits Done directly
      expect(
        find.byKey(const ValueKey('service_order_visit_status_done')),
        findsNothing,
      );

      final completeBtn = find.text('Complete service order');
      await tester.tap(completeBtn);
      await tester.pump();
      /*
      for (var i = 0;
          i < 60 &&
              (mockHttp.recordedPuts.isEmpty ||
                  soSignals.unsyncedCount.value > 0);
          i++) {
      */
      // Gene - Dec, 12, 2026: keep waiting until the watch stream moves order 2001 into completed orders, not just until PUT fires
      for (var i = 0;
          i < 60 &&
              (mockHttp.recordedPuts.isEmpty ||
                  soSignals.unsyncedCount.value > 0 ||
                  !soSignals.allCompletedOrders.value.any((o) => o.id == 2001));
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      final soSnackTexts = find
          .descendant(of: find.byType(SnackBar), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      expect(
        mockHttp.recordedPuts.isNotEmpty && soSignals.unsyncedCount.value == 0,
        isTrue,
        reason: 'Expected SO PUT; puts=${mockHttp.recordedPuts.length}, '
            'unsynced=${soSignals.unsyncedCount.value}, isSyncing=${soSignals.isSyncing.value}, '
            'syncError=${soSignals.syncError.value}, snacks=$soSnackTexts',
      );

      final wirePut = mockHttp.recordedPuts.last;
      expect(wirePut.queryParameters['VisitStatus'], 'Done');
      expect(wirePut.queryParameters['SupportStatus'], 'Resolved');
      expect(wirePut.queryParameters['StartTimestamp'], isNotEmpty);
      /*
      expect(wirePut.queryParameters['StopTimestamp'], isNotEmpty);
      */
      /*
      expect(wirePut.queryParameters['Duration'], isNotEmpty);
      */
      // Gene - Nov, 30, 2026: Live ServiceOrders ASP.NET binds Duration as DateTime?, so non-DateTime minute strings are omitted on PUT.
      expect(wirePut.queryParameters.containsKey('Duration'), isFalse);

      expect(wirePut.rawMultipartBody, contains('name="Image1"'));
      expect(wirePut.rawMultipartBody, contains('name="Image2"'));
      expect(wirePut.rawMultipartBody, contains('name="Image3"'));
      expect(wirePut.rawMultipartBody, contains('name="Image4"'));
      expect(wirePut.rawMultipartBody, contains('name="HouseFrontPicture"'));
      expect(wirePut.rawMultipartBody,
          contains('name="ClientSignature"; filename="clientsignature.png"'));
      /*
      // Gene - Nov, 30, 2026: Verify ServiceOrderDetailScreen online completion calls updatetiming and marks timing history synced.
      expect(
        mockHttp.recordedTimingPaths.any((p) => p.endsWith('/updatetiming')),
        isTrue,
      );
      final timingRows = await tester.runAsync(
        () => db.workTimingHistoryDao.getByUserAndDate(
          orderType: WorkTimingEntry.orderTypeServiceOrder,
        ),
      );
      expect(timingRows, isNotEmpty);
      expect(timingRows!.first.isSynced, isTrue);
      */
      final soClockRows = await tester.runAsync(
        () => db.workClockSessionsDao.getOrderSessions(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 2001,
        ),
      );
      expect(soClockRows, hasLength(1));
      expect(soClockRows!.single.status, WorkClockStatus.completed);
      expect(soClockRows.single.stoppedAtUtc, isNotNull);
      expect(soClockRows.single.pauseReason, 'Completed');

      expect(soSignals.filteredOrders.value.any((o) => o.id == 2001), isFalse);
      expect(
          soSignals.allCompletedOrders.value.any((o) => o.id == 2001), isTrue);

      final completedSo = (await tester
          .runAsync(() => db.serviceOrdersDao.getOrderById(2001)))!;
      await tester.pumpWidget(
        _wrapScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: ServiceOrderSitePhotosCard(
                order: completedSo,
                signals: soSignals,
              ),
            ),
          ),
        ),
      );
      /*
      await _pumpUntil(
        tester,
        () => find.text('5 / 5').evaluate().isNotEmpty,
        reason: 'Expected ServiceOrderSitePhotosCard to render 5 / 5 photos',
      );
      expect(find.text('5 / 5'), findsOneWidget);
      */
      // Gene - Dec, 14, 2026: expect 6 / 6 on ServiceOrderSitePhotosCard with image4 Speed Test included
      await _pumpUntil(
        tester,
        () => find.text('6 / 6').evaluate().isNotEmpty,
        reason: 'Expected ServiceOrderSitePhotosCard to render 6 / 6 photos',
      );
      expect(find.text('6 / 6'), findsOneWidget);
    } finally {
      AuthSignals.instance.currentUser.value = prevAuthUser;
      await tester.runAsync(() async {
        soSignals.dispose();
        await db.close();
      });
    }
  });

  test(
      '(e) SO Offline -> Online E2E & Concurrent In-Flight Guard: preserves Done + local Start/Stop timing when server GET is stale',
      () async {
    final db = AppDatabase.forTesting();
    final soApi = _DelayedSoApi();
    final start = DateTime(2026, 11, 30, 9, 0).toUtc();
    final stop = DateTime(2026, 11, 30, 9, 15).toUtc();
    soApi.remoteOrders[2002] = _soDto(
      2002,
      supportStatus: 'Open',
      visitStatus: 'In Progress',
      assignedEmail: _techEmail,
      startTimestamp: start,
    );

    final soSignals = ServiceOrdersSignals(api: soApi, dao: db.serviceOrdersDao)
      ..setTechnicianEmail(_techEmail);

    final osConnController =
        StreamController<List<ConnectivityResult>>.broadcast();
    NetworkConnectivityService.resetInstance();
    NetworkConnectivityService.instance.initialize(
      initialConnected: false,
      osConnectivityStream: osConnController.stream,
    );
    final connSub = NetworkConnectivityService.instance.addOnlineListener(() {
      unawaited(soSignals.syncWorker!.syncPendingOrders());
    });

    try {
      await soSignals.fetchRemote();
      await _waitUntil(() => soSignals.allOrders.value.isNotEmpty);

      // Go offline and submit initial In Progress draft.
      soApi.offline = true;
      await soSignals.submitCompletion(
        soSignals.allOrders.value.single.copyWith(
          visitStatus: 'In Progress',
          supportStatus: 'Open',
          visitRemarks: 'Draft 1',
          image1: _validJpegDataUrl,
        ),
      );
      expect(soSignals.syncWorker!.pendingCount.value, 1);

      // Restore online, hold first sync upload open, submit final Done completion with all 4 photos + PNG signature while upload #1 is in flight!
      soApi.offline = false;
      final holdFirst = Completer<void>();
      soApi.holdFirstUpdate = holdFirst;

      final firstSyncFuture = soSignals.syncWorker!.syncPendingOrders();
      await _waitUntil(() => soSignals.syncWorker!.isSyncing.value);

      // Concurrent newer local Done edit while GET on server still returns In Progress without stopTimestamp.
      await db.serviceOrdersDao.insertOrUpdateOrder(
        _soDto(
          2002,
          supportStatus: 'Resolved',
          visitStatus: 'Done',
          assignedEmail: _techEmail,
          startTimestamp: start,
          stopTimestamp: stop,
          visitRemarks: 'Completed all photos',
          image1: _validJpegDataUrl,
          image2: _validJpegDataUrl,
          image3: _validJpegDataUrl,
          houseFrontPicture: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        ),
        synced: false,
      );

      holdFirst.complete();
      await firstSyncFuture;
      await _waitUntil(() => soSignals.syncWorker!.pendingCount.value == 0);

      final finalServer = soApi.remoteOrders[2002]!;
      expect(finalServer.visitStatus, 'Done');
      expect(finalServer.supportStatus, 'Resolved');

      final finalLocal = (await db.serviceOrdersDao.getOrderById(2002))!;
      expect(finalLocal.isSynced, isTrue);
      expect(finalLocal.visitStatus, 'Done');
      expect(finalLocal.startTimestamp, start);
      expect(finalLocal.stopTimestamp, stop);
      expect(soSignals.syncWorker!.pendingCount.value, 0);
    } finally {
      connSub();
      await osConnController.close();
      soSignals.dispose();
      await db.close();
    }
  });

  test(
      '(f) Edit Report Photo Count Regression: ReportSignals.attachedPhotoCount counts all 4 existing photos on selectedJobOrder',
      () {
    final existingFourPhotoJob = JobOrderDto(
      id: 1500,
      ticketNumber: 'JO-1500',
      customerName: 'Edit Report Customer',
      address: '15 Edit St',
      status: 'Scheduled',
      modemRouterSN: 'ONT-1500',
      signedContractImage: '/tmp/signed_contract.jpg',
      setupImage: '/tmp/setup.jpg',
      boxReadingImage: '/tmp/box_reading.jpg',
      routerReadingImage: '/tmp/router_reading.jpg',
      clientSignature: '/tmp/signature.png',
    );
    final rep = ReportSignals()..setJobOrder(existingFourPhotoJob);
    /*
    expect(rep.attachedPhotoCount.value, 4);
    expect(rep.hasSignature.value, isTrue);

    rep.setPhoto(JobPhoto.setup, _validJpegDataUrl);
    expect(rep.attachedPhotoCount.value, 4);
    */
    // Gene - Dec, 14, 2026: attachedPhotoCount counts the 3 report photos and ignores legacy signedContractImage
    expect(rep.attachedPhotoCount.value, 3);
    expect(rep.hasSignature.value, isTrue);

    rep.setPhoto(JobPhoto.setup, _validJpegDataUrl);
    expect(rep.attachedPhotoCount.value, 3);
  });

  test(
      '(g) PowerSync Replicated Mode E2E: JO & SO stage pending_attachments atomically, update in-memory allOrders, and flush coalesced multipart PATCH via connector',
      () async {
    final psDb = await Zone.root.run(() async {
      final db = PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'replicated_e2e.db'),
        logger: Logger.detached('powersync.replicated.qa')..level = Level.OFF,
      );
      await db.initialize();
      return db;
    });
    final appDb = AppDatabase(psDb);
    final mockGatewayAdapter = _MockGatewayAdapter();
    final gatewayDio = Dio()..httpClientAdapter = mockGatewayAdapter;
    final gatewayClient = PowerSyncGatewayClient(
      baseUrl: 'https://gateway.example.com',
      dio: gatewayDio,
    );
    final storage = SecureStorageService.instance;
    await storage.write(AppConstants.keyPowerSyncGatewayToken, 'gateway-jwt');
    await storage.write(
      AppConstants.keyPowerSyncGatewayTokenExpiresAt,
      DateTime.now().toUtc().add(const Duration(hours: 2)).toIso8601String(),
    );

    final joApi = _QaJobOrdersApi();
    final soApi = _DelayedSoApi();
    final uploadedEntities = <(String, int)>[];

    final repo = JobRepository(
      appDb.jobOrdersDao,
      api: joApi,
      pendingAttachments: appDb.pendingAttachmentsDao,
      runInTransaction: psDb.writeTransaction,
      isReplicatedMode: () => true,
    );
    final soSignals = ServiceOrdersSignals(
      api: soApi,
      dao: appDb.serviceOrdersDao,
      pendingAttachments: appDb.pendingAttachmentsDao,
      runInTransaction: psDb.writeTransaction,
      isReplicatedMode: () => true,
    )..setTechnicianEmail(_techEmail);

    final connector = SwitchFiberBackendConnector(
      storage: storage,
      endpoint: 'https://powersync.example.com',
      gatewayClient: gatewayClient,
      pendingAttachments: appDb.pendingAttachmentsDao,
      syncConflicts: appDb.syncConflictsDao,
      localIdMap: appDb.localIdMapDao,
      onEntityUploaded: (table, id) => uploadedEntities.add((table, id)),
    );

    try {
      await psDb.execute(
        'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          '3001',
          'JO-3001',
          'Rep JO Customer',
          '30 Rep St',
          'Scheduled',
          _techEmail
        ],
      );
      await psDb.execute(
        'INSERT INTO service_orders (id, account_number, full_name, address, support_status, visit_status, assigned_email) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          '3002',
          'SO-3002',
          'Rep SO Customer',
          '31 Rep St',
          'Open',
          'Scheduled',
          _techEmail
        ],
      );
      await psDb.execute('DELETE FROM ps_crud');

      await repo.saveCompletionReport(
        id: 3001,
        onsiteStatus: 'Done',
        onsiteRemarks: 'Replicated install',
        opticalPower: -19.0,
        modemRouterSN: 'ONT-3001',
        routerModel: 'Huawei 5v5',
        nap: 'NAP-01',
        signedContractImage: _validJpegDataUrl,
        setupImage: _validJpegDataUrl,
        boxReadingImage: _validJpegDataUrl,
        routerReadingImage: _validJpegDataUrl,
        clientSignature: _validPngDataUrl,
      );
      await repo.completeJob(3001, technicianEmail: _techEmail);

      await soSignals.submitCompletion(
        _soDto(
          3002,
          supportStatus: 'Resolved',
          visitStatus: 'Done',
          assignedEmail: _techEmail,
          image1: _validJpegDataUrl,
          image2: _validJpegDataUrl,
          image3: _validJpegDataUrl,
          // Gene - Dec, 14, 2026: test offline staging and upload of image4 alongside existing SO slots
          image4: _validJpegDataUrl,
          houseFrontPicture: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        ),
      );

      // Immediate in-memory optimistic update in replicated mode.
      expect(
        soSignals.allOrders.value.firstWhere((o) => o.id == 3002).visitStatus,
        'Done',
      );

      final joAtts = await appDb.pendingAttachmentsDao
          .getAllForEntity('job_orders', '3001');
      final soAtts = await appDb.pendingAttachmentsDao
          .getAllForEntity('service_orders', '3002');
      expect(joAtts.length, 5);
      /*
      expect(soAtts.length, 5);
      */
      expect(soAtts.length, 6);
      for (final att in [...joAtts, ...soAtts]) {
        expect(File(att.filePath!).existsSync(), isTrue);
      }

      await connector.uploadData(psDb);

      expect(uploadedEntities, contains(('job_orders', 3001)));
      expect(uploadedEntities, contains(('service_orders', 3002)));
      expect(mockGatewayAdapter.uploads.length, 2);

      final joUpload = mockGatewayAdapter.uploads
          .firstWhere((u) => u.path.contains('/JobOrders/3001'));
      expect(joUpload.method, 'PATCH');
      for (final slot in const [
        'signed_contract_image',
        'setup_image',
        'box_reading_image',
        'router_reading_image',
        'client_signature',
      ]) {
        expect(joUpload.rawMultipartBody, contains('name="$slot"'));
      }

      final soUpload = mockGatewayAdapter.uploads
          .firstWhere((u) => u.path.contains('/ServiceOrders/3002'));
      expect(soUpload.method, 'PATCH');
      /*
      for (final slot in const [
        'image1',
        'image2',
        'image3',
        'house_front_picture',
        'client_signature',
      ]) {
      */
      for (final slot in const [
        'image1',
        'image2',
        'image3',
        'image4',
        'house_front_picture',
        'client_signature',
      ]) {
        expect(soUpload.rawMultipartBody, contains('name="$slot"'));
      }

      expect(
        await appDb.pendingAttachmentsDao.getAllForEntity('job_orders', '3001'),
        isEmpty,
      );
      expect(
        await appDb.pendingAttachmentsDao
            .getAllForEntity('service_orders', '3002'),
        isEmpty,
      );
    } finally {
      soSignals.dispose();
      await appDb.close();
    }
  });

  testWidgets(
      '(h) UI / Responsive / Theme / Accessibility QA: zero overflows & 48dp touch targets across 375x812 and 768x1024 in Light/Dark & 1.0x/1.5x text scale',
      (tester) async {
    final db = AppDatabase.forTesting();
    final activeStart =
        DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final joApi = _QaJobOrdersApi()
      ..store[4001] = _joJson(
        4001,
        status: 'Scheduled',
        assignedEmail: _techEmail,
        startTimeStamp: activeStart,
      );
    final soApi = _DelayedSoApi()
      ..remoteOrders[5001] = _soDto(
        5001,
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: _techEmail,
        startTimestamp: activeStart,
      );

    final repo = JobRepository(db.jobOrdersDao, api: joApi);
    final joSignals = JobsSignals(repo)..setTechnicianEmail(_techEmail);
    final soSignals = ServiceOrdersSignals(api: soApi, dao: db.serviceOrdersDao)
      ..setTechnicianEmail(_techEmail);

    final capturedErrors = <String>[];
    final prevOnError = FlutterError.onError;
    var activeTag = '';
    FlutterError.onError = (details) {
      capturedErrors.add(
        '[$activeTag] ${details.toString()}',
      );
    };

    try {
      await tester.runAsync(() async {
        await joSignals.fetchRemote();
        await soSignals.fetchRemote();
        await _waitUntil(() =>
            joSignals.allJobs.value.isNotEmpty &&
            soSignals.allOrders.value.isNotEmpty);
      });

      final configs = [
        (size: const Size(375, 812), theme: AppTheme.lightTheme, scale: 1.0),
        (size: const Size(375, 812), theme: AppTheme.darkTheme, scale: 1.5),
        (size: const Size(768, 1024), theme: AppTheme.lightTheme, scale: 1.0),
        (size: const Size(768, 1024), theme: AppTheme.darkTheme, scale: 1.5),
      ];

      for (final cfg in configs) {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = cfg.size;
        final cfgLabel =
            '${cfg.size.width.toInt()}x${cfg.size.height.toInt()} ${cfg.theme.brightness.name} ${cfg.scale}x';

        // 1. JobOrdersScreen
        activeTag = 'JobOrdersScreen ($cfgLabel)';
        await tester.pumpWidget(
          _wrapScreen(
            JobOrdersScreen(
              jobsSignals: joSignals,
              serviceOrdersSignals: soSignals,
            ),
            theme: cfg.theme,
            textScale: cfg.scale,
          ),
        );
        await _pumpFrames(tester, count: 6);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        // 2. JobOrderDetailScreen
        activeTag = 'JobOrderDetailScreen ($cfgLabel)';
        await tester.pumpWidget(
          _wrapScreen(
            JobOrderDetailScreen(
              jobId: 4001,
              jobsSignals: joSignals,
            ),
            theme: cfg.theme,
            textScale: cfg.scale,
          ),
        );
        await _pumpFrames(tester, count: 6);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        // 3. CreateReportScreen
        activeTag = 'CreateReportScreen ($cfgLabel)';
        final rep = ReportSignals()
          ..setJobOrder(joSignals.allJobs.value.single)
          ..routerSerial.value = 'ONT-4001';
        await tester.pumpWidget(
          _wrapScreen(
            CreateReportScreen(
              jobsSignals: joSignals,
              reportSignals: rep,
              pickImage: (_) async => _validJpegDataUrl,
              scanBarcode: (_) async => 'ONT-4001',
            ),
            theme: cfg.theme,
            textScale: cfg.scale,
          ),
        );
        await _pumpFrames(tester, count: 6);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        // 4. ServiceOrdersScreen
        activeTag = 'ServiceOrdersScreen ($cfgLabel)';
        await tester.pumpWidget(
          _wrapScreen(
            ServiceOrdersScreen(
              signals: soSignals,
              jobsSignals: joSignals,
            ),
            theme: cfg.theme,
            textScale: cfg.scale,
          ),
        );
        await _pumpFrames(tester, count: 6);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        // 5. ServiceOrderDetailScreen
        activeTag = 'ServiceOrderDetailScreen ($cfgLabel)';
        await tester.pumpWidget(
          _wrapScreen(
            ServiceOrderDetailScreen(
              orderId: 5001,
              signals: soSignals,
              jobsSignals: joSignals,
              pickImage: (_) async => _validJpegDataUrl,
              scanBarcode: (_) async => 'ONT-5001',
            ),
            theme: cfg.theme,
            textScale: cfg.scale,
          ),
        );
        await _pumpFrames(tester, count: 6);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      }
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.runAsync(() async {
        await joSignals.dispose();
        soSignals.dispose();
        await db.close();
      });
    }

    expect(
      capturedErrors,
      isEmpty,
      reason:
          'Expected zero FlutterError/overflow exceptions across responsive/theme/scale passes',
    );
  });

  // Gene - Nov, 30, 2026: Verify changeOrderStatus('Reschedule') sends updateTiming and marks WorkTimingHistory synced when online.
  test(
      '(i) SO changeOrderStatus Reschedule calls updateTiming and marks WorkTimingHistory synced when online',
      () async {
    final db = AppDatabase.forTesting();
    final api = _DelayedSoApi();
    final start = DateTime.now().toUtc().subtract(const Duration(minutes: 4));
    final order = _soDto(
      2099,
      supportStatus: 'Open',
      visitStatus: 'In Progress',
      assignedEmail: _techEmail,
      startTimestamp: start,
    );
    api.remoteOrders[2099] = order;

    final prevAuthUser = AuthSignals.instance.currentUser.value;
    AuthSignals.instance.currentUser.value = UserModel(
      id: 7,
      username: 'tech7',
      fname: 'Tech',
      lname: 'Seven',
      email: _techEmail,
    );
    final signals = ServiceOrdersSignals(
      api: api,
      dao: db.serviceOrdersDao,
      timingHistory: db.workTimingHistoryDao,
    )..setTechnicianEmail(_techEmail);

    try {
      await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 2099,
        userId: 7,
      );
      await signals.fetchRemote();
      await _waitUntil(() => signals.allOrders.value.any((o) => o.id == 2099));
      final loaded = signals.allOrders.value.firstWhere((o) => o.id == 2099);
      final ok = await signals.changeOrderStatus(
        loaded,
        visitStatus: 'Reschedule',
        visitRemarks: 'Customer requested next slot',
      );
      expect(ok, isTrue);
      /*
      expect(api.updatedTimings, hasLength(1));
      expect(api.updatedTimings.single['joId'], 2099);

      final rows = await db.workTimingHistoryDao.getByUserAndDate(
        orderType: WorkTimingEntry.orderTypeServiceOrder,
      );
      expect(rows, hasLength(1));
      expect(rows.single.orderId, 2099);
      expect(rows.single.isSynced, isTrue);
      */
      // Gene - Dec, 13, 2026: assert active v2 clock closes on SO 2099 reschedule
      final rows = await db.workClockSessionsDao.getOrderSessions(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 2099,
      );
      expect(rows, hasLength(1));
      expect(rows.single.status, WorkClockStatus.completed);
      expect(rows.single.stoppedAtUtc, isNotNull);
      expect(rows.single.pauseReason, 'Rescheduled');
      expect(rows.single.stopNotes, 'Customer requested next slot');
    } finally {
      AuthSignals.instance.currentUser.value = prevAuthUser;
      signals.dispose();
      await db.close();
    }
  });

  // Gene - Nov, 30, 2026: Verify remote Windows server paths (e.g. D:\Switch\Images\...) are classified as server refs rather than local captured files on mobile/macOS.
  test(
      '(j) PhotoStorageService classifies Windows server image paths as remote refs on non-Windows hosts',
      () {
    if (!Platform.isWindows) {
      const remoteWinPath =
          r'D:\Switch\Images\JobOrder\4999\4999-SetupImage..jpg';
      expect(
          PhotoStorageService.instance.isCapturedImage(remoteWinPath), isFalse);
      expect(JobOrderDto.isRemoteServerImageRef(remoteWinPath), isTrue);
      expect(PhotoStorageService.instance.isCapturedImage('/tmp/local.jpg'),
          isTrue);
      expect(JobOrderDto.isRemoteServerImageRef('/tmp/local.jpg'), isFalse);
    }
  });

  // Gene - Nov, 30, 2026: Simulate strict ASP.NET PUT /api/JobOrders/{id} that wipes omitted IFormFile slots: Save report (PUT #1) followed by Complete job (PUT #2) must re-hydrate from GetJobOrderImage and preserve all uploaded media.
  test(
      '(k) JO 2-PUT ASP.NET preservation: Complete job after Save report hydrates and re-attaches server images plus offloads inline fallback photos',
      () async {
    final db = AppDatabase.forTesting();
    final strictApi = _StrictAspNetJobOrdersApi(
      initialJob: _joJson(4999, status: 'Scheduled', assignedEmail: _techEmail),
    );
    final repo = JobRepository(
      db.jobOrdersDao,
      api: strictApi,
      timingHistory: db.workTimingHistoryDao,
    );
    final joSignals = JobsSignals(repo)..setTechnicianEmail(_techEmail);

    try {
      await joSignals.fetchRemote();
      await _waitUntil(() => joSignals.allJobs.value.any((j) => j.id == 4999));

      // PUT #1: Save report with 4 photos + PNG signature.
      /*
      await repo.saveCompletionReport(
        id: 4999,
        onsiteStatus: 'Done',
        onsiteRemarks: 'Report saved first',
        opticalPower: -18.5,
        modemRouterSN: 'ONT-STRICT-4999',
        routerModel: 'Huawei 5v5',
        nap: 'NAP-01',
        signedContractImage: _validJpegDataUrl,
        setupImage: _validJpegDataUrl,
        boxReadingImage: _validJpegDataUrl,
        routerReadingImage: _validJpegDataUrl,
        clientSignature: _validPngDataUrl,
      );
      */
      // Gene - Dec, 14, 2026: include required LCP, port, VLAN, and connection type in 2-PUT test
      await repo.saveCompletionReport(
        id: 4999,
        onsiteStatus: 'Done',
        onsiteRemarks: 'Report saved first',
        opticalPower: -18.5,
        modemRouterSN: 'ONT-STRICT-4999',
        routerModel: 'Huawei 5v5',
        lcp: 'LCP 001',
        nap: 'NAP-01',
        port: 'PORT 001',
        vlan: 'VLAN 100',
        connectionType: 'PPPoE',
        signedContractImage: _validJpegDataUrl,
        setupImage: _validJpegDataUrl,
        boxReadingImage: _validJpegDataUrl,
        routerReadingImage: _validJpegDataUrl,
        clientSignature: _validPngDataUrl,
      );
      await _waitUntil(
        () => strictApi.putCount == 1 && joSignals.unsyncedCount.value == 0,
      );

      // Even though strictApi ignored BoxReadingImage (matching staging server bug), SQLite must keep a local file path instead of raw base64 data: URL.
      final rawAfterPut1 = await db.db.get(
        'SELECT box_reading_image, setup_image, client_signature FROM job_orders WHERE id = ?',
        ['4999'],
      );
      final boxColAfterPut1 =
          rawAfterPut1['box_reading_image']?.toString() ?? '';
      expect(boxColAfterPut1.startsWith('data:'), isFalse,
          reason: 'SQLite must offload inline base64 to disk file');
      expect(
        rawAfterPut1['setup_image']?.toString(),
        contains(r'D:\Switch\Images\JobOrder\4999'),
      );

      // PUT #2: Complete job (triggers second PUT after server returned D:\Switch\Images\... paths).
      final current = (await db.jobOrdersDao.getJobById(4999))!;
      final res = await joSignals.completeJob(current);
      expect(res?.success, isTrue);
      expect(strictApi.putCount, 2);
      expect(strictApi.fetchImagesCalls, greaterThanOrEqualTo(1));

      // Strict server must still hold all 4 supported uploaded images after PUT #2!
      final serverImages = strictApi.images[4999]!;
      expect(serverImages['setupImageFile'], isNotNull);
      expect(serverImages['routerReadingImageFile'], isNotNull);
      expect(serverImages['signedContractImageFile'], isNotNull);
      expect(serverImages['clientSignatureFile'], isNotNull);
      expect(
        (serverImages['clientSignatureFile'] as Map)['contentType'],
        'image/png',
      );
      expect(strictApi.job['status'], 'Completed');
      expect(strictApi.job['onsiteStatus'], 'Done');
    } finally {
      await joSignals.dispose();
      await db.close();
    }
  });

  // Gene - Nov, 30, 2026: Simulate strict ASP.NET PUT /api/ServiceOrders/{id} that wipes omitted IFormFile slots: follow-up status/remark PUT must re-hydrate from GetServiceOrderImage and preserve all 5 images.
  test(
      '(l) SO 2-PUT ASP.NET preservation: second PUT after photo upload re-hydrates GetServiceOrderImage and preserves all 5 images',
      () async {
    final db = AppDatabase.forTesting();
    final strictSoApi = _StrictAspNetServiceOrdersApi(
      initialOrder: _soDto(
        5999,
        supportStatus: 'Pending',
        visitStatus: 'Scheduled',
        assignedEmail: _techEmail,
        startTimestamp:
            DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
      ),
    );
    final soSignals = ServiceOrdersSignals(
      api: strictSoApi,
      dao: db.serviceOrdersDao,
      timingHistory: db.workTimingHistoryDao,
    )..setTechnicianEmail(_techEmail);

    try {
      await soSignals.fetchRemote();
      await _waitUntil(
          () => soSignals.allOrders.value.any((o) => o.id == 5999));

      /*
      // PUT #1: Upload all 4 photos + PNG signature while Done.
      final first = soSignals.allOrders.value.firstWhere((o) => o.id == 5999);
      final ok1 = await soSignals.submitCompletion(
        first.copyWith(
          visitStatus: 'Done',
          supportStatus: 'Resolved',
          visitRemarks: 'Initial upload',
          image1: _validJpegDataUrl,
          image2: _validJpegDataUrl,
          image3: _validJpegDataUrl,
          houseFrontPicture: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        ),
      );
      expect(ok1, isTrue);
      await _waitUntil(
        () => strictSoApi.putCount == 1 && soSignals.unsyncedCount.value == 0,
      );
      expect(strictSoApi.serverImages.keys, containsAll([
        'clientSignature',
        'image1',
        'image2',
        'image3',
        'houseFrontPicture',
      ]));

      // PUT #2: Follow-up remarks edit on the synced order holding D:\Switch\Images\ServiceOrder\5999\... strings.
      final synced = (await db.serviceOrdersDao.getOrderById(5999))!;
      expect(synced.image1, contains(r'D:\Switch\Images\ServiceOrder\5999'));
      final ok2 = await soSignals.submitCompletion(
        synced.copyWith(visitRemarks: 'Follow-up note'),
      );
      expect(ok2, isTrue);
      await _waitUntil(
        () => strictSoApi.putCount == 2 && soSignals.unsyncedCount.value == 0,
      );

      expect(strictSoApi.fetchImagesCalls, greaterThanOrEqualTo(1));
      expect(strictSoApi.serverImages.keys, containsAll([
        'clientSignature',
        'image1',
        'image2',
        'image3',
        'houseFrontPicture',
      ]), reason: 'Second SO PUT must preserve all 5 images via GetServiceOrderImage hydration');
      expect(strictSoApi.serverOrder.visitRemarks, 'Follow-up note');
      */
      // Gene - Dec, 8, 2026: upload photos while open in PUT #1, finalize Done in PUT #2 preserving all 5 images, and verify a 3rd edit on Done is blocked
      // PUT #1: Upload all 4 photos + PNG signature while still open (Scheduled).
      final first = soSignals.allOrders.value.firstWhere((o) => o.id == 5999);
      final ok1 = await soSignals.submitCompletion(
        first.copyWith(
          visitStatus: 'Scheduled',
          supportStatus: 'Open',
          visitRemarks: 'Initial upload',
          image1: _validJpegDataUrl,
          image2: _validJpegDataUrl,
          image3: _validJpegDataUrl,
          image4: _validJpegDataUrl,
          houseFrontPicture: _validJpegDataUrl,
          clientSignature: _validPngDataUrl,
        ),
      );
      expect(ok1, isTrue);
      await _waitUntil(
        () => strictSoApi.putCount == 1 && soSignals.unsyncedCount.value == 0,
      );
      expect(
          strictSoApi.serverImages.keys,
          containsAll([
            'clientSignature',
            'image1',
            'image2',
            'image3',
            'image4',
            'houseFrontPicture',
          ]));

      // PUT #2: Finalize completion on the synced order holding D:\Switch\Images\ServiceOrder\5999\... strings.
      final synced = (await db.serviceOrdersDao.getOrderById(5999))!;
      expect(synced.image1, contains(r'D:\Switch\Images\ServiceOrder\5999'));
      final ok2 = await soSignals.submitCompletion(
        synced.copyWith(
          visitStatus: 'Done',
          supportStatus: 'Resolved',
          visitRemarks: 'Follow-up note',
        ),
      );
      expect(ok2, isTrue);
      await _waitUntil(
        () => strictSoApi.putCount == 2 && soSignals.unsyncedCount.value == 0,
      );

      expect(strictSoApi.fetchImagesCalls, greaterThanOrEqualTo(1));
      /*
      expect(
          strictSoApi.serverImages.keys,
          containsAll([
            'clientSignature',
            'image1',
            'image2',
            'image3',
            'houseFrontPicture',
          ]),
          reason:
              'Second SO PUT must preserve all 5 images via GetServiceOrderImage hydration');
      */
      expect(
          strictSoApi.serverImages.keys,
          containsAll([
            'clientSignature',
            'image1',
            'image2',
            'image3',
            'image4',
            'houseFrontPicture',
          ]),
          reason:
              'Second SO PUT must preserve all 6 images via GetServiceOrderImage hydration');
      expect(strictSoApi.serverOrder.visitRemarks, 'Follow-up note');

      // PUT #3: Further mutations once Done/Resolved are blocked.
      final completed = (await db.serviceOrdersDao.getOrderById(5999))!;
      final ok3 = await soSignals.submitCompletion(
        completed.copyWith(visitRemarks: 'Tamper after Done'),
      );
      expect(ok3, isFalse);
    } finally {
      soSignals.dispose();
      await db.close();
    }
  });

  // Gene - Nov, 30, 2026: Verify ServiceOrdersApi.updateServiceOrder omits non-DateTime Duration ('3') and blank numeric/date values while preserving valid ISO DateTime and numeric parameters.
  test(
      '(m) ServiceOrdersApi.updateServiceOrder omits non-DateTime Duration and blank numeric/date params',
      () async {
    final mockHttp = _MockSoHttpAdapter();
    final prevBlock = ApiClient.blockNetworkForTesting;
    final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
    ApiClient.blockNetworkForTesting = false;
    ApiClient.instance.dio.httpClientAdapter = mockHttp;

    try {
      final api = ServiceOrdersApi(ApiClient.instance);
      await api.updateServiceOrder(869, {
        'visitStatus': 'Done',
        'duration': '3',
        'createdDate': '',
        'serviceCharge': '',
        'itemQuantity1': '',
      });

      final put1 = mockHttp.recordedPuts.single;
      expect(put1.queryParameters['VisitStatus'], 'Done');
      expect(put1.queryParameters.containsKey('Duration'), isFalse);
      expect(put1.queryParameters.containsKey('CreatedDate'), isFalse);
      expect(put1.queryParameters.containsKey('ServiceCharge'), isFalse);
      expect(put1.queryParameters.containsKey('ItemQuantity1'), isFalse);

      await api.updateServiceOrder(869, {
        'visitStatus': 'Done',
        'duration': '2026-08-23T00:00:00',
        'serviceCharge': 150.0,
        'itemQuantity1': 2,
      });

      final put2 = mockHttp.recordedPuts.last;
      expect(put2.queryParameters['Duration'], '2026-08-23T00:00:00');
      expect(put2.queryParameters['ServiceCharge'], '150.0');
      expect(put2.queryParameters['ItemQuantity1'], '2');
    } finally {
      ApiClient.instance.dio.httpClientAdapter = prevAdapter;
      ApiClient.blockNetworkForTesting = prevBlock;
    }
  });

  // Gene - Nov, 30, 2026: Regression test verifying ServiceOrderSitePhotosCard and JobSitePhotosCard keep compact empty/loading banners when 0 photos exist so scrolling back up does not expand/collapse height and snap scroll to bottom.
  testWidgets(
      '(n) ServiceOrderSitePhotosCard & JobSitePhotosCard do not expand 5-tile GridView while loading 0 photos',
      (tester) async {
    final db = AppDatabase.forTesting();
    final soFetchGate = Completer<Map<String, dynamic>?>();
    final joFetchGate = Completer<Map<String, dynamic>?>();
    final emptySo = _soDto(
      6001,
      supportStatus: 'Pending',
      visitStatus: 'Scheduled',
      assignedEmail: _techEmail,
    );
    final emptyJo = JobOrderDto.fromJson(
      _joJson(6002, status: 'Scheduled', assignedEmail: _techEmail),
    );
    final soApi = _DelayedImagesSoApi(
      initialOrder: emptySo,
      gate: soFetchGate,
    );
    final joApi = _DelayedImagesJoApi(
      initialJob: _joJson(6002, status: 'Scheduled', assignedEmail: _techEmail),
      gate: joFetchGate,
    );
    final soSignals = ServiceOrdersSignals(
      api: soApi,
      dao: db.serviceOrdersDao,
      timingHistory: db.workTimingHistoryDao,
    )..setTechnicianEmail(_techEmail);
    final joSignals = JobsSignals(
      JobRepository(
        db.jobOrdersDao,
        api: joApi,
        timingHistory: db.workTimingHistoryDao,
      ),
    )..setTechnicianEmail(_techEmail);

    try {
      // 1. ServiceOrderSitePhotosCard: pending fetch with 0 photos must NOT render GridView.
      await tester.pumpWidget(
        _wrapScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: ServiceOrderSitePhotosCard(
                order: emptySo,
                signals: soSignals,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(GridView), findsNothing,
          reason:
              'SO card must keep compact banner while loading with 0 photos');
      expect(find.text('Checking server for site photos...'), findsOneWidget);
      final loadingHeight =
          tester.getSize(find.byType(ServiceOrderSitePhotosCard)).height;

      soFetchGate.complete(null);
      await _pumpUntil(
        tester,
        () => find
            .text('No site photos attached yet. Tap refresh to check server.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byType(GridView), findsNothing);
      expect(
        find.text('No site photos attached yet. Tap refresh to check server.'),
        findsOneWidget,
      );
      final settledHeight =
          tester.getSize(find.byType(ServiceOrderSitePhotosCard)).height;
      expect(loadingHeight, lessThanOrEqualTo(settledHeight + 1.0),
          reason:
              'SO card must not collapse in height when settling from loading -> empty');
      expect((loadingHeight - settledHeight).abs(), lessThan(60.0),
          reason:
              'SO card height delta must stay bounded without mounting 5-tile GridView');

      // 2. JobSitePhotosCard: pending fetch with 0 photos must NOT render GridView.
      await tester.pumpWidget(
        _wrapScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: JobSitePhotosCard(
                job: emptyJo,
                jobsSignals: joSignals,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(GridView), findsNothing,
          reason:
              'JO card must keep compact banner while loading with 0 photos');
      expect(find.text('Checking server for site photos...'), findsOneWidget);
      final joLoadingHeight =
          tester.getSize(find.byType(JobSitePhotosCard)).height;

      joFetchGate.complete(null);
      await _pumpUntil(
        tester,
        () => find
            .text('No site photos attached yet. Tap refresh to check server.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byType(GridView), findsNothing);
      expect(
        find.text('No site photos attached yet. Tap refresh to check server.'),
        findsOneWidget,
      );
      final joSettledHeight =
          tester.getSize(find.byType(JobSitePhotosCard)).height;
      expect(joLoadingHeight, lessThanOrEqualTo(joSettledHeight + 1.0),
          reason:
              'JO card must not collapse in height when settling from loading -> empty');
      expect((joLoadingHeight - joSettledHeight).abs(), lessThan(60.0),
          reason:
              'JO card height delta must stay bounded without mounting 6-tile GridView');
    } finally {
      await tester.runAsync(() async {
        soSignals.dispose();
        await joSignals.dispose();
        await db.close();
      });
    }
  });

  // Gene - Nov, 30, 2026: Regression test verifying tokenless legacy /Users/login sessions persist keyLegacySessionActive and restore cleanly offline until cleared.
  test(
      '(o) Legacy tokenless /Users/login persists offline cold-start session until cleared',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    final prevBlock = ApiClient.blockNetworkForTesting;
    final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
    ApiClient.blockNetworkForTesting = false;
    ApiClient.instance.dio.httpClientAdapter = _MockLegacyLoginAdapter();

    try {
      final auth = AuthService(
        gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
      );
      final loggedIn = await auth.login(
        username: 'tech_demo',
        password: 'demo-password',
      );
      expect(loggedIn.email, _techEmail);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyLegacySessionActive),
        '1',
      );
      expect(await SecureStorageService.instance.getToken(), isNull);

      // Simulate cold start offline (network blocked).
      ApiClient.blockNetworkForTesting = true;
      final restored = await auth.restoreSession();
      expect(restored, isNotNull);
      expect(restored!.email, _techEmail);
      expect(restored.username, 'tech_demo');

      // Explicit sign-out / clearCredentials must revoke legacy session restore.
      await SecureStorageService.instance.clearCredentials();
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyLegacySessionActive),
        isNull,
      );
      expect(await auth.restoreSession(), isNull);
    } finally {
      ApiClient.instance.dio.httpClientAdapter = prevAdapter;
      ApiClient.blockNetworkForTesting = prevBlock;
    }
  });

  // Gene - Nov, 30, 2026: Regression test verifying JobsSignals.fetchRemote refreshes pendingCount from SQLite before checking so offline-completed JOs flush immediately on cold-start/sign-in.
  test(
      '(p) JobsSignals.fetchRemote flushes pre-existing unsynced SQLite JO on cold-start',
      () async {
    final db = AppDatabase.forTesting();
    final strictApi = _StrictAspNetJobOrdersApi(
      initialJob: _joJson(4888, status: 'Scheduled', assignedEmail: _techEmail),
    );
    final pendingCompleted = JobOrderDto.fromJson(
      _joJson(
        4888,
        status: 'Completed',
        onsiteStatus: 'Done',
        assignedEmail: _techEmail,
        modemRouterSN: 'ONT-COLD-4888',
        setupImage: _validJpegDataUrl,
        routerReadingImage: _validJpegDataUrl,
        signedContractImage: _validJpegDataUrl,
        clientSignature: _validPngDataUrl,
      ),
    );
    // Seed unsynced record BEFORE creating JobRepository/JobsSignals so pendingCount starts at 0.
    await db.jobOrdersDao.insertOrUpdateJob(pendingCompleted, synced: false);

    final joSignals = JobsSignals(
      JobRepository(
        db.jobOrdersDao,
        api: strictApi,
        timingHistory: db.workTimingHistoryDao,
      ),
    )..setTechnicianEmail(_techEmail);

    try {
      expect(joSignals.repository.syncWorker.pendingCount.value, 0);
      await joSignals.fetchRemote(initial: true);

      expect(strictApi.putCount, 1);
      expect(strictApi.job['status'], 'Completed');
      expect(strictApi.job['onsiteStatus'], 'Done');
      expect(strictApi.job['modemRouterSN'], 'ONT-COLD-4888');
      /*
      expect(joSignals.unsyncedCount.value, 0);
      */
      // Gene - Dec, 12, 2026: wait for the watch stream to deliver the synced row after cold-start flush
      await _waitUntil(
        () =>
            joSignals.allJobs.value.any((j) => j.id == 4888 && j.isSynced) &&
            joSignals.unsyncedCount.value == 0,
      );
      expect(joSignals.unsyncedCount.value, 0);
    } finally {
      await joSignals.dispose();
      await db.close();
    }
  });
}

class _MockLegacyLoginAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.method == 'POST' && options.path.endsWith('/Users/login')) {
      return ResponseBody.fromString(
        jsonEncode({
          'user': {
            'id': 2,
            'username': 'tech_demo',
            'fname': 'Tech',
            'lname': 'Demo',
            'email': _techEmail,
            'accessLevelId': 2,
            'active': true,
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString('{}', 404);
  }
}

class _DelayedImagesSoApi extends _StrictAspNetServiceOrdersApi {
  _DelayedImagesSoApi({required super.initialOrder, required this.gate});

  final Completer<Map<String, dynamic>?> gate;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) => gate.future;
}

class _DelayedImagesJoApi extends _StrictAspNetJobOrdersApi {
  _DelayedImagesJoApi({required super.initialJob, required this.gate});

  final Completer<Map<String, dynamic>?> gate;

  @override
  Future<Map<String, dynamic>?> fetchImages(int id) => gate.future;
}

class _StrictAspNetJobOrdersApi extends JobOrdersApi {
  _StrictAspNetJobOrdersApi({required Map<String, dynamic> initialJob})
      : job = Map<String, dynamic>.from(initialJob);

  Map<String, dynamic> job;
  final Map<int, Map<String, dynamic>> images = {};
  int putCount = 0;
  int fetchImagesCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async {
    return (job['status']?.toString().toLowerCase() ?? '') ==
            status.toLowerCase()
        ? [Map<String, dynamic>.from(job)]
        : const [];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async =>
      fetchByStatus(status);

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async =>
      id == job['id'] ? Map<String, dynamic>.from(job) : null;

  @override
  Future<Map<String, dynamic>?> fetchImages(int id) async {
    fetchImagesCalls++;
    return images[id] == null ? null : Map<String, dynamic>.from(images[id]!);
  }

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    // Live ASP.NET rejects non-multipart calls and would wipe omitted images.
    throw ApiException(message: 'Expected multipart FormData', statusCode: 415);
  }

  @override
  Future<void> updateMultipart(int id, FormData formData) async {
    putCount++;
    final fields = <String, String>{
      for (final f in formData.fields) f.key: f.value,
    };
    const wireToGetKey = <String, String>{
      'SetupImage': 'setupImageFile',
      'RouterReadingImage': 'routerReadingImageFile',
      'SignedContractImage': 'signedContractImageFile',
      'ClientSignature': 'clientSignatureFile',
      // Omit BoxReadingImage intentionally to simulate live staging backend quirk while testing disk offload!
      'PortLabelImage': 'portLabelImageFile',
      'HouseFront': 'houseFrontFile',
    };
    const wireToDtoKey = <String, String>{
      'SetupImage': 'setupImage',
      'RouterReadingImage': 'routerReadingImage',
      'SignedContractImage': 'signedContractImage',
      'ClientSignature': 'clientSignature',
      'PortLabelImage': 'portLabelImage',
      'HouseFront': 'houseFront',
    };

    // Strict ASP.NET simulation: RESET every image slot unless re-sent as non-empty MultipartFile.
    final nextImages = <String, dynamic>{};
    for (final dtoKey in [
      'setupImage',
      'routerReadingImage',
      'signedContractImage',
      'clientSignature',
      'boxReadingImage',
      'portLabelImage',
      'houseFront',
    ]) {
      job[dtoKey] = '';
    }

    for (final entry in formData.files) {
      final wireKey = entry.key;
      final getKey = wireToGetKey[wireKey];
      final dtoKey = wireToDtoKey[wireKey];
      if (getKey == null || dtoKey == null || entry.value.length == 0) continue;
      final isPng = (entry.value.filename ?? '').toLowerCase().endsWith('.png');
      final ext = isPng ? 'png' : 'jpg';
      job[dtoKey] = 'D:\\Switch\\Images\\JobOrder\\$id\\$id-$wireKey..$ext';
      nextImages[getKey] = {
        'fileContents': _validJpegBase64,
        'contentType': isPng ? 'image/png' : 'image/jpeg',
        'fileDownloadName': '$id-$wireKey..$ext',
      };
    }
    images[id] = nextImages;

    if (fields['status'] != null) job['status'] = fields['status'];
    if (fields['onsiteStatus'] != null) {
      job['onsiteStatus'] = fields['onsiteStatus'];
    }
    if (fields['onsiteRemarks'] != null) {
      job['onsiteRemarks'] = fields['onsiteRemarks'];
    }
    if (fields['modemRouterSN'] != null) {
      job['modemRouterSN'] = fields['modemRouterSN'];
    }
  }
}

class _StrictAspNetServiceOrdersApi extends ServiceOrdersApi {
  _StrictAspNetServiceOrdersApi({required ServiceOrderDto initialOrder})
      : serverOrder = initialOrder;

  ServiceOrderDto serverOrder;
  final Map<String, Map<String, dynamic>> serverImages = {};
  int putCount = 0;
  int fetchImagesCalls = 0;

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [serverOrder];

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async =>
      id == serverOrder.id ? serverOrder : null;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async {
    fetchImagesCalls++;
    if (id != serverOrder.id) return null;
    return {
      if (serverImages['clientSignature'] != null)
        'clientSignatureFile': serverImages['clientSignature'],
      if (serverImages['image1'] != null) 'image1File': serverImages['image1'],
      if (serverImages['image2'] != null) 'image2File': serverImages['image2'],
      if (serverImages['image3'] != null) 'image3File': serverImages['image3'],
      if (serverImages['image4'] != null) 'image4File': serverImages['image4'],
      if (serverImages['houseFrontPicture'] != null)
        'houseFrontPictureFile': serverImages['houseFrontPicture'],
    };
  }

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    putCount++;
    final nextImages = <String, Map<String, dynamic>>{};
    String serverPathFor(String slot) {
      final raw = payload[slot]?.toString().trim() ?? '';
      if (!DataUrl.isDataUrl(raw)) return '';
      final isPng = DataUrl.mimeTypeOf(raw) == 'image/png';
      final ext = isPng ? 'png' : 'jpg';
      nextImages[slot] = {
        'fileContents': _validJpegBase64,
        'contentType': isPng ? 'image/png' : 'image/jpeg',
        'fileDownloadName': '$id-$slot..$ext',
      };
      return 'D:\\Switch\\Images\\ServiceOrder\\$id\\$id-$slot..$ext';
    }

    final cs = serverPathFor('clientSignature');
    final i1 = serverPathFor('image1');
    final i2 = serverPathFor('image2');
    final i3 = serverPathFor('image3');
    final i4 = serverPathFor('image4');
    final hf = serverPathFor('houseFrontPicture');

    serverImages
      ..clear()
      ..addAll(nextImages);

    serverOrder = serverOrder.copyWith(
      visitStatus:
          payload['visitStatus']?.toString() ?? serverOrder.visitStatus,
      supportStatus:
          payload['supportStatus']?.toString() ?? serverOrder.supportStatus,
      visitRemarks:
          payload['visitRemarks']?.toString() ?? serverOrder.visitRemarks,
      clientSignature: cs,
      image1: i1,
      image2: i2,
      image3: i3,
      image4: i4,
      houseFrontPicture: hf,
    );
    return true;
  }
}
