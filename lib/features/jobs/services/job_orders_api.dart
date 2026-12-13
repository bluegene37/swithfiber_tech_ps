import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/network_exceptions.dart';

/// The two job-order calls the app makes, behind an interface so the
/// repository and sync worker can be exercised without a server.
abstract class JobOrdersApi {
  /// `GET /api/JobOrders/status/{status}`: every job order in one status.
  /// The server matches the status case-insensitively.
  Future<List<Map<String, dynamic>>> fetchByStatus(String status);

  /// `GET /api/JobOrders/status-assigned`: filter by status and optional
  /// assigned technician email.
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) =>
      fetchByStatus(status);

  /// `GET /api/JobOrders/status-date`: filter by status, date range, or both.
  /// [dateFrom] and [dateTo] filter on `dateInstalled` (format yyyy-MM-dd).
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) =>
      fetchByStatus(status ?? '');

  /// `GET /api/JobOrders/{id}`: one record as the server holds it now, or
  /// null when it no longer exists.
  Future<Map<String, dynamic>?> fetchById(int id);

  // Gene - Nov 5, 2026: Added fetchImages to retrieve base64 photo proofs and signature from GET /api/JobOrders/{id}/GetJobOrderImage.
  /// `GET /api/JobOrders/{id}/GetJobOrderImage`: base64 file payloads for
  /// photo proofs and subscriber signature.
  Future<Map<String, dynamic>?> fetchImages(int id) async => null;

  /// `PUT /api/JobOrders/{id}` with the complete record. Throws an
  /// [ApiException] whose `statusCode` is 404 when the record is gone.
  Future<void> update(int id, Map<String, dynamic> body);

  // Gene - Nov 5, 2026: Added updateMultipart to support multipart/form-data image uploads via PUT /api/JobOrders/{id}.
  /// `PUT /api/JobOrders/{id}` with multipart form data including photo files.
  Future<void> updateMultipart(int id, FormData formData) async =>
      update(id, {});

  /*
  // Gene - Nov, 25, 2026: Added createtiming and updatetiming contract methods for Job Order Start/Finish tracking.
  /// `POST /api/JobOrders/createtiming`: record technician start timestamp.
  Future<void> createTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    DateTime? endTime,
    String? idempotencyKey,
  }) async {}

  /// `PUT /api/JobOrders/updatetiming`: record technician finish timestamp.
  Future<void> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {}
  */
  // Gene - Dec, 13, 2026: legacy JO timing endpoints replaced by /api/v2/WorkClocks and work_clock_sessions
}

/// [JobOrdersApi] over the shared, certificate-pinned [ApiClient].
class DioJobOrdersApi implements JobOrdersApi {
  final ApiClient _api;

  DioJobOrdersApi([ApiClient? api]) : _api = api ?? ApiClient.instance;

  // Gene - Nov, 13, 2026: Shared list-response validator so non-list error payloads throw instead of returning [] and pruning cached jobs.
  List<Map<String, dynamic>> _extractMapList(dynamic data, String endpoint) {
    if (data == null) return const [];
    if (data is! List) {
      throw FormatException('Unexpected non-list response from $endpoint');
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async {
    final cleanStatus = Uri.encodeComponent(status.trim());
    final response = await _api.get('/JobOrders/status/$cleanStatus');
    /*
    final data = response.data;
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
    */
    return _extractMapList(response.data, '/JobOrders/status/$cleanStatus');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async {
    final queryParams = <String, dynamic>{
      'status': status.trim(),
      if (assignedEmail != null && assignedEmail.trim().isNotEmpty)
        'assignedEmail': assignedEmail.trim(),
    };
    final response = await _api.get(
      '/JobOrders/status-assigned',
      queryParameters: queryParams,
    );
    /*
    final data = response.data;
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
    */
    return _extractMapList(response.data, '/JobOrders/status-assigned');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final queryParams = <String, dynamic>{};
    if (status != null && status.trim().isNotEmpty) {
      queryParams['status'] = status.trim();
    }
    if (dateFrom != null) {
      queryParams['dateFrom'] =
          '${dateFrom.year}-${dateFrom.month.toString().padLeft(2, '0')}-${dateFrom.day.toString().padLeft(2, '0')}';
    }
    if (dateTo != null) {
      queryParams['dateTo'] =
          '${dateTo.year}-${dateTo.month.toString().padLeft(2, '0')}-${dateTo.day.toString().padLeft(2, '0')}';
    }

    final response = await _api.get(
      '/JobOrders/status-date',
      queryParameters: queryParams.isEmpty ? null : queryParams,
    );
    /*
    final data = response.data;
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
    */
    return _extractMapList(response.data, '/JobOrders/status-date');
  }

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async {
    try {
      final response = await _api.get('/JobOrders/$id');
      final data = response.data;
      return data is Map<String, dynamic> ? data : null;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  // Gene - Nov 5, 2026: Implemented fetchImages over GET /JobOrders/{id}/GetJobOrderImage.
  @override
  Future<Map<String, dynamic>?> fetchImages(int id) async {
    try {
      final response = await _api.get('/JobOrders/$id/GetJobOrderImage');
      final data = response.data;
      return data is Map<String, dynamic> ? data : null;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /*
  /// Sent with no `Authorization` header. The endpoint accepts the update
  /// without one: the owner's bare curl with this exact body succeeds where
  /// the app's tokened request was answered with HTTP 500, so the token is
  /// left off until the backend team says otherwise.
  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    await _api.put(
      '/JobOrders/$id',
      data: body,
      options: Options(extra: {ApiClient.skipAuthOption: true}),
    );
  }

  // Gene - Nov 5, 2026: Implemented updateMultipart over PUT /JobOrders/{id} with multipart/form-data.
  @override
  Future<void> updateMultipart(int id, FormData formData) async {
    await _api.put(
      '/JobOrders/$id',
      data: formData,
      options: Options(
        contentType: 'multipart/form-data',
        extra: {ApiClient.skipAuthOption: true},
      ),
    );
  }
  */
  // Gene - Nov, 28, 2026: Always attach Authorization Bearer token on JobOrders PUT/POST endpoints and include Idempotency-Key on timing calls per hardened gateway contract.
  /*
  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    await _api.put(
      '/JobOrders/$id',
      data: body,
    );
  }
  */
  // Gene - Nov, 30, 2026: Encode scalar JobOrders PUT updates as multipart/form-data (FormData) because live ASP.NET Core returns HTTP 415 Unsupported Media Type for application/json.
  @override
  Future<void> update(int id, Map<String, dynamic> body) async {
    final formMap = <String, dynamic>{};
    body.forEach((key, value) {
      if (value != null) {
        formMap[key] = value.toString();
      }
    });
    await _api.put(
      '/JobOrders/$id',
      data: FormData.fromMap(formMap),
      options: Options(contentType: 'multipart/form-data'),
    );
  }

  @override
  Future<void> updateMultipart(int id, FormData formData) async {
    await _api.put(
      '/JobOrders/$id',
      data: formData,
      options: Options(
        contentType: 'multipart/form-data',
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
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before hitting timing API
    if (joId <= 0) {
      throw ArgumentError.value(joId, 'joId', 'Must be a positive integer');
    }
    final startIso = startTime.toUtc().toIso8601String();
    final endIso = (endTime ?? startTime).toUtc().toIso8601String();
    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : 'jo_${joId}_create_${startTime.toUtc().millisecondsSinceEpoch}';
    await _api.post(
      '/JobOrders/createtiming',
      data: {
        'joId': joId,
        'techId': techId,
        'startTime': startIso,
        'endTime': endIso,
      },
      options: Options(headers: {'Idempotency-Key': key}),
    );
  }

  @override
  Future<void> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before hitting timing API
    if (joId <= 0) {
      throw ArgumentError.value(joId, 'joId', 'Must be a positive integer');
    }
    final startIso = startTime.toUtc().toIso8601String();
    final endIso = endTime.toUtc().toIso8601String();
    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : 'jo_${joId}_update_${endTime.toUtc().millisecondsSinceEpoch}';
    await _api.put(
      '/JobOrders/updatetiming',
      data: {
        'joId': joId,
        'techId': techId,
        'startTime': startIso,
        'endTime': endIso,
      },
      options: Options(headers: {'Idempotency-Key': key}),
    );
  }
  */
}
