// Gene - Dec, 18, 2026: fetch and cache Application front-of-house photos for JO and SO cards
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../network/api_client.dart';
import '../network/network_exceptions.dart';
import '../utils/data_url.dart';
import '../widgets/order_reference_photos_strip.dart';
import 'remote_photo_cache_service.dart';

typedef ApplicationJsonGetter = Future<dynamic> Function(
  String path, {
  Map<String, dynamic>? queryParameters,
});

Uint8List? _decodePhotoBytes(String? raw) {
  final clean = raw?.trim();
  if (clean == null || clean.isEmpty) return null;
  final dataBytes = DataUrl.decode(clean);
  if (dataBytes != null && dataBytes.isNotEmpty) return dataBytes;
  try {
    final decoded = base64Decode(clean);
    if (decoded.isNotEmpty) return decoded;
  } catch (_) {}
  return null;
}

String? _normalizePhotoHttpUrl(String? raw) {
  final clean = raw?.trim();
  if (clean == null || clean.isEmpty || clean.toLowerCase() == 'null') {
    return null;
  }
  final normalized = OrderReferencePhotosStrip.normalizeDirectImageUrl(clean);
  if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
    return normalized;
  }
  return null;
}

/// Front-of-house photo resolved from a subscriber Application or fallback JO lookup.
class ApplicationHouseFrontPhoto {
  final Uint8List? bytes;
  final String? url;
  final String? contentType;

  const ApplicationHouseFrontPhoto({
    this.bytes,
    this.url,
    this.contentType,
  });

  bool get hasPhoto =>
      (bytes != null && bytes!.isNotEmpty) || (url != null && url!.isNotEmpty);

  Map<String, dynamic> toJson() => {
        if (bytes != null && bytes!.isNotEmpty)
          'fileContents': base64Encode(bytes!),
        if (contentType != null && contentType!.trim().isNotEmpty)
          'contentType': contentType!.trim(),
        if (url != null && url!.trim().isNotEmpty) 'url': url!.trim(),
      };

  factory ApplicationHouseFrontPhoto.fromJson(Map<String, dynamic> json) {
    final bytes = _decodePhotoBytes(json['fileContents']?.toString());
    final url = _normalizePhotoHttpUrl(json['url']?.toString());
    final contentType = json['contentType']?.toString().trim();
    return ApplicationHouseFrontPhoto(
      bytes: bytes,
      url: url,
      contentType: (contentType != null && contentType.isNotEmpty)
          ? contentType
          : null,
    );
  }
}

class _CacheEntry<T> {
  final T value;
  const _CacheEntry(this.value);
}

class _RemoteJobRef {
  final int? id;
  final String? applicationId;
  final ApplicationHouseFrontPhoto? inlineHouseFront;
  final bool hasRawHouseFront;

  const _RemoteJobRef({
    this.id,
    this.applicationId,
    this.inlineHouseFront,
    this.hasRawHouseFront = false,
  });
}

/// Fetches and caches Application front-of-house images when a JO or SO lacks one.
class ApplicationPhotoService {
  static final ApplicationPhotoService instance =
      ApplicationPhotoService._internal();

  ApplicationPhotoService._internal() {
    RemotePhotoCacheService.instance.addInvalidateAllListener(clearCache);
  }

  ApplicationJsonGetter? _customGetJson;
  final Map<String, _CacheEntry<ApplicationHouseFrontPhoto?>> _photoCache = {};
  final Map<String, Future<ApplicationHouseFrontPhoto?>> _inFlightPhoto = {};
  final Map<int, _CacheEntry<_RemoteJobRef?>> _remoteJobByIdCache = {};
  final Map<String, _CacheEntry<_RemoteJobRef?>> _remoteJobBySubscriberCache =
      {};

  @visibleForTesting
  void setJsonGetterForTesting(ApplicationJsonGetter? getter) {
    _customGetJson = getter;
  }

  @visibleForTesting
  void resetForTesting() {
    _customGetJson = null;
    clearCache();
  }

  void clearCache() {
    _photoCache.clear();
    _inFlightPhoto.clear();
    _remoteJobByIdCache.clear();
    _remoteJobBySubscriberCache.clear();
  }

  static String? cleanId(dynamic raw) {
    if (raw == null) return null;
    final clean = raw.toString().trim();
    if (clean.isEmpty ||
        clean == '-' ||
        clean == '0' ||
        clean.toLowerCase() == 'null') {
      return null;
    }
    return clean;
  }

  static String? extractApplicationIdFromRawJson(String? rawJson) {
    final raw = rawJson?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      const keys = <String>[
        'applicationId',
        'applicationIdValue',
        'applicationid',
        'ApplicationId',
        'application_id',
      ];
      for (final key in keys) {
        final cleaned = cleanId(decoded[key]);
        if (cleaned != null) return cleaned;
      }
    } catch (_) {}
    return null;
  }

  Future<({dynamic data, bool transientError})> _safeGet(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    if (_customGetJson == null && ApiClient.isNetworkBlocked) {
      return (data: null, transientError: true);
    }
    try {
      final dynamic data;
      if (_customGetJson != null) {
        data = await _customGetJson!(path, queryParameters: queryParameters);
      } else {
        final response = await ApiClient.instance.get<dynamic>(
          path,
          queryParameters: queryParameters,
          options: Options(
            extra: const {ApiClient.suppressUnauthorizedOption: true},
          ),
        );
        data = response.data;
      }
      return (data: data, transientError: false);
    } on ApiException catch (e) {
      if (e.statusCode == 404 ||
          e.statusCode == 400 ||
          e.statusCode == 401 ||
          e.statusCode == 403) {
        return (data: null, transientError: false);
      }
      if (e.isTransient || e.isRateLimited) {
        return (data: null, transientError: true);
      }
      return (data: null, transientError: true);
    } catch (_) {
      return (data: null, transientError: true);
    }
  }

  static dynamic _decodeIfJsonString(dynamic raw) {
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        try {
          return jsonDecode(trimmed);
        } catch (_) {}
      }
    }
    return raw;
  }

  static Map<String, dynamic>? _unwrapMap(dynamic raw) {
    var payload = _decodeIfJsonString(raw);
    if (payload is Map) {
      final map = Map<String, dynamic>.from(payload);
      final nested = _decodeIfJsonString(map['data']);
      if (nested is Map) {
        payload = Map<String, dynamic>.from(nested);
      } else if (nested is List) {
        payload = nested;
      } else {
        return map.isEmpty ? null : map;
      }
    }
    if (payload is List) {
      for (final item in payload) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if (map.isNotEmpty) return map;
        }
      }
      return null;
    }
    if (payload is Map) {
      final map = Map<String, dynamic>.from(payload);
      return map.isEmpty ? null : map;
    }
    return null;
  }

  static List<Map<String, dynamic>> _extractListItems(dynamic raw) {
    final decoded = _decodeIfJsonString(raw);
    dynamic listLike;
    if (decoded is List) {
      listLike = decoded;
    } else if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final data = _decodeIfJsonString(map['data']);
      if (map['items'] is List) {
        listLike = map['items'];
      } else if (data is Map && data['items'] is List) {
        listLike = data['items'];
      } else if (data is List) {
        listLike = data;
      }
    }
    if (listLike is! List) return const [];
    return [
      for (final item in listLike)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static String? _pickString(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final raw = map[key];
      if (raw == null) continue;
      final clean = raw.toString().trim();
      if (clean.isEmpty || clean.toLowerCase() == 'null') continue;
      return clean;
    }
    return null;
  }

  static int? _parseInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static ApplicationHouseFrontPhoto? _extractFile(dynamic val) {
    if (val == null) return null;
    if (val is Map) {
      final map = Map<String, dynamic>.from(val);
      final bytes =
          _decodePhotoBytes(_pickString(map, ['fileContents', 'FileContents']));
      if (bytes != null) {
        return ApplicationHouseFrontPhoto(
          bytes: bytes,
          contentType: _pickString(map, ['contentType', 'ContentType']),
        );
      }
      final url = _normalizePhotoHttpUrl(_pickString(map, ['url', 'Url']));
      if (url != null) {
        return ApplicationHouseFrontPhoto(url: url);
      }
      return null;
    }
    if (val is String) {
      final clean = val.trim();
      if (clean.isEmpty || clean.toLowerCase() == 'null') return null;
      final dataBytes = DataUrl.decode(clean);
      if (dataBytes != null && dataBytes.isNotEmpty) {
        return ApplicationHouseFrontPhoto(bytes: dataBytes);
      }
      final url = _normalizePhotoHttpUrl(clean);
      if (url != null) {
        return ApplicationHouseFrontPhoto(url: url);
      }
    }
    return null;
  }

  static ApplicationHouseFrontPhoto? _extractHouseFront(
    Map<String, dynamic> map,
  ) {
    const keys = <String>[
      'houseFrontPictureFile',
      'housefrontpicturefile',
      'HouseFrontPictureFile',
      'houseFrontFile',
      'HouseFrontFile',
      'houseFrontPicture',
      'housefrontpicture',
      'HouseFrontPicture',
      'houseFront',
      'HouseFront',
    ];
    for (final key in keys) {
      if (!map.containsKey(key)) continue;
      final parsed = _extractFile(map[key]);
      if (parsed != null && parsed.hasPhoto) {
        return parsed;
      }
    }
    return null;
  }

  void _cacheSuccess(List<String> keys, ApplicationHouseFrontPhoto photo) {
    final seen = <String>{};
    for (final rawKey in keys) {
      final key = rawKey.trim().toLowerCase();
      if (key.isEmpty || !seen.add(key)) continue;
      _photoCache[key] = _CacheEntry<ApplicationHouseFrontPhoto?>(photo);
      unawaited(
        RemotePhotoCacheService.instance.writeCachedJsonByKey(
          'applications',
          key,
          photo.toJson(),
        ),
      );
    }
  }

  /// Fetch an Application's Front of House photo by numeric row ID or canonical `applicationid`.
  Future<ApplicationHouseFrontPhoto?> fetchByApplicationId(
    String applicationId,
  ) {
    final clean = cleanId(applicationId);
    if (clean == null) return Future.value(null);
    final cacheKey = clean.toLowerCase();

    final cached = _photoCache[cacheKey];
    if (cached != null) return Future.value(cached.value);

    final pending = _inFlightPhoto[cacheKey];
    if (pending != null) return pending;

    final future = _fetchByApplicationIdUncached(clean).whenComplete(() {
      _inFlightPhoto.remove(cacheKey);
    });
    _inFlightPhoto[cacheKey] = future;
    return future;
  }

  Future<ApplicationHouseFrontPhoto?> _fetchByApplicationIdUncached(
    String clean,
  ) async {
    final cacheKey = clean.toLowerCase();
    final diskJson = await RemotePhotoCacheService.instance.readCachedJsonByKey(
      'applications',
      cacheKey,
    );
    if (diskJson != null) {
      final diskPhoto = ApplicationHouseFrontPhoto.fromJson(diskJson);
      if (diskPhoto.hasPhoto) {
        _photoCache[cacheKey] =
            _CacheEntry<ApplicationHouseFrontPhoto?>(diskPhoto);
        return diskPhoto;
      }
    }

    var hadTransientError = false;
    final triedImageIds = <String>{};
    final encodedClean = Uri.encodeComponent(clean);
    final looksShortNumeric =
        clean.length <= 10 && int.tryParse(clean) != null;

    if (!looksShortNumeric) {
      triedImageIds.add(cacheKey);
      final imgRes = await _safeGet('/Applications/$encodedClean/GetApplicationImages');
      hadTransientError = hadTransientError || imgRes.transientError;
      final imgMap = _unwrapMap(imgRes.data);
      if (imgMap != null) {
        final photo = _extractHouseFront(imgMap);
        if (photo != null && photo.hasPhoto) {
          _cacheSuccess([cacheKey], photo);
          return photo;
        }
      }
    }

    var appRes = await _safeGet('/v2/Applications/$encodedClean');
    hadTransientError = hadTransientError || appRes.transientError;
    var record = _unwrapMap(appRes.data);
    if (record == null) {
      appRes = await _safeGet('/Applications/$encodedClean');
      hadTransientError = hadTransientError || appRes.transientError;
      record = _unwrapMap(appRes.data);
    }

    if (record != null) {
      final canonical = cleanId(
        _pickString(record, [
          'applicationid',
          'applicationId',
          'applicationIdValue',
          'Applicationid',
          'ApplicationId',
        ]),
      );
      final inlinePhoto = _extractHouseFront(record);
      if (inlinePhoto != null && inlinePhoto.hasPhoto) {
        _cacheSuccess(
          [cacheKey, if (canonical != null) canonical.toLowerCase()],
          inlinePhoto,
        );
        return inlinePhoto;
      }
      if (canonical != null && !triedImageIds.contains(canonical.toLowerCase())) {
        triedImageIds.add(canonical.toLowerCase());
        final canonicalImgRes = await _safeGet(
          '/Applications/${Uri.encodeComponent(canonical)}/GetApplicationImages',
        );
        hadTransientError = hadTransientError || canonicalImgRes.transientError;
        final canonicalMap = _unwrapMap(canonicalImgRes.data);
        if (canonicalMap != null) {
          final photo = _extractHouseFront(canonicalMap);
          if (photo != null && photo.hasPhoto) {
            _cacheSuccess([cacheKey, canonical.toLowerCase()], photo);
            return photo;
          }
        }
      }
    }

    if (looksShortNumeric && !triedImageIds.contains(cacheKey)) {
      triedImageIds.add(cacheKey);
      final imgRes =
          await _safeGet('/Applications/$encodedClean/GetApplicationImages');
      hadTransientError = hadTransientError || imgRes.transientError;
      final imgMap = _unwrapMap(imgRes.data);
      if (imgMap != null) {
        final photo = _extractHouseFront(imgMap);
        if (photo != null && photo.hasPhoto) {
          _cacheSuccess([cacheKey], photo);
          return photo;
        }
      }
    }

    if (!hadTransientError) {
      _photoCache[cacheKey] =
          const _CacheEntry<ApplicationHouseFrontPhoto?>(null);
    }
    return null;
  }

  _RemoteJobRef _toRemoteJobRef(Map<String, dynamic> map) {
    final id = _parseInt(map['id'] ?? map['Id'] ?? map['ID']);
    final appId = cleanId(
      _pickString(map, [
        'applicationId',
        'ApplicationId',
        'applicationIdValue',
        'ApplicationIdValue',
        'applicationid',
        'application_id',
      ]),
    );
    final rawHouse = _pickString(map, [
      'houseFront',
      'HouseFront',
      'house_front',
      'houseFrontPicture',
      'HouseFrontPicture',
    ]);
    final inline = rawHouse == null ? null : _extractFile(rawHouse);
    final hasRaw = rawHouse != null &&
        rawHouse.isNotEmpty &&
        rawHouse != '-' &&
        rawHouse.toLowerCase() != 'null';
    return _RemoteJobRef(
      id: id,
      applicationId: appId,
      inlineHouseFront: inline,
      hasRawHouseFront: hasRaw,
    );
  }

  Future<_RemoteJobRef?> _fetchRemoteJobById(int jobId) async {
    final cached = _remoteJobByIdCache[jobId];
    if (cached != null) return cached.value;

    var hadTransientError = false;
    var res = await _safeGet('/v2/JobOrders/$jobId');
    hadTransientError = hadTransientError || res.transientError;
    var map = _unwrapMap(res.data);
    if (map == null) {
      res = await _safeGet('/JobOrders/$jobId');
      hadTransientError = hadTransientError || res.transientError;
      map = _unwrapMap(res.data);
    }

    final ref = map == null ? null : _toRemoteJobRef(map);
    if (!hadTransientError) {
      _remoteJobByIdCache[jobId] = _CacheEntry<_RemoteJobRef?>(ref);
    }
    return ref;
  }

  static int _statusPriority(String? rawStatus) {
    final token = (rawStatus ?? '')
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_-]+'), '');
    if (token == 'activated') return 3;
    if (token == 'completed' || token == 'done') return 2;
    if (token == 'cancelled' || token == 'canceled' || token == 'failed') {
      return 0;
    }
    return 1;
  }

  Map<String, dynamic>? _pickBestJobOrder(
    List<Map<String, dynamic>> candidates, {
    required String accountNumber,
    required String username,
  }) {
    final acctLower = accountNumber.toLowerCase();
    final userLower = username.toLowerCase();
    if (acctLower.isEmpty && userLower.isEmpty) return null;

    final ranked = <({
      Map<String, dynamic> map,
      int tier,
      int statusPriority,
      int hasAppId,
      int id,
    })>[];

    for (final map in candidates) {
      final joAcct = (_pickString(map, [
                'accountNo',
                'AccountNo',
                'accountNumber',
                'AccountNumber',
                'accountno',
                'account_no',
              ]) ??
              '')
          .toLowerCase();
      final joUser =
          (_pickString(map, ['username', 'Username', 'name', 'Name']) ?? '')
              .toLowerCase();

      var tier = 0;
      if (acctLower.isNotEmpty && joAcct.isNotEmpty && joAcct == acctLower) {
        tier = 2;
      } else if (userLower.isNotEmpty &&
          joUser.isNotEmpty &&
          joUser == userLower) {
        tier = 1;
      }
      if (tier == 0) continue;

      final appId = cleanId(
        _pickString(map, [
          'applicationId',
          'ApplicationId',
          'applicationIdValue',
          'ApplicationIdValue',
          'applicationid',
          'application_id',
        ]),
      );
      ranked.add((
        map: map,
        tier: tier,
        statusPriority: _statusPriority(_pickString(map, ['status', 'Status'])),
        hasAppId: appId != null ? 1 : 0,
        id: _parseInt(map['id'] ?? map['Id'] ?? map['ID']) ?? 0,
      ));
    }

    if (ranked.isEmpty) return null;
    ranked.sort((a, b) {
      if (b.tier != a.tier) return b.tier.compareTo(a.tier);
      if (b.statusPriority != a.statusPriority) {
        return b.statusPriority.compareTo(a.statusPriority);
      }
      if (b.hasAppId != a.hasAppId) return b.hasAppId.compareTo(a.hasAppId);
      return b.id.compareTo(a.id);
    });
    return ranked.first.map;
  }

  Future<_RemoteJobRef?> _findRemoteJobForSubscriber({
    String? accountNumber,
    String? username,
  }) async {
    final cleanAcct = cleanId(accountNumber) ?? '';
    final cleanUser = cleanId(username) ?? '';
    if (cleanAcct.isEmpty && cleanUser.isEmpty) return null;

    final cacheKey = '${cleanAcct.toLowerCase()}|${cleanUser.toLowerCase()}';
    final cached = _remoteJobBySubscriberCache[cacheKey];
    if (cached != null) return cached.value;

    var hadTransientError = false;
    Map<String, dynamic>? match;

    if (cleanAcct.isNotEmpty) {
      final acctRes = await _safeGet(
        '/v2/JobOrders',
        queryParameters: {
          'accountNo': cleanAcct,
          'pageNumber': 1,
          'pageSize': 10,
        },
      );
      hadTransientError = hadTransientError || acctRes.transientError;
      match = _pickBestJobOrder(
        _extractListItems(acctRes.data),
        accountNumber: cleanAcct,
        username: cleanUser,
      );
    }

    if (match == null && cleanUser.isNotEmpty) {
      final userRes = await _safeGet(
        '/v2/JobOrders',
        queryParameters: {
          'search': cleanUser,
          'pageNumber': 1,
          'pageSize': 10,
        },
      );
      hadTransientError = hadTransientError || userRes.transientError;
      match = _pickBestJobOrder(
        _extractListItems(userRes.data),
        accountNumber: cleanAcct,
        username: cleanUser,
      );
    }

    final ref = match == null ? null : _toRemoteJobRef(match);
    if (!hadTransientError) {
      _remoteJobBySubscriberCache[cacheKey] =
          _CacheEntry<_RemoteJobRef?>(ref);
    }
    return ref;
  }

  /// Resolve a Job Order's Front of House photo from its linked Application.
  Future<ApplicationHouseFrontPhoto?> fetchForJobOrder({
    required int jobId,
    String? applicationId,
  }) async {
    final cleanAppId = cleanId(applicationId);
    if (cleanAppId != null) {
      return fetchByApplicationId(cleanAppId);
    }
    final remote = await _fetchRemoteJobById(jobId);
    final remoteAppId = remote?.applicationId;
    if (remoteAppId != null) {
      return fetchByApplicationId(remoteAppId);
    }
    return null;
  }

  /// Resolve a Service Order's Front of House photo from its linked Application or JO.
  Future<ApplicationHouseFrontPhoto?> fetchForServiceOrder({
    String? applicationId,
    int? matchingJobId,
    String? accountNumber,
    String? username,
  }) async {
    final triedAppIds = <String>{};
    final cleanAcct = cleanId(accountNumber) ?? '';
    final cleanAppId = cleanId(applicationId);

    if (cleanAppId != null) {
      triedAppIds.add(cleanAppId.toLowerCase());
      final photo = await fetchByApplicationId(cleanAppId);
      if (photo != null && photo.hasPhoto) return photo;
    } else if (matchingJobId != null) {
      final photo = await fetchForJobOrder(jobId: matchingJobId);
      if (photo != null && photo.hasPhoto) return photo;
    } else {
      final remote = await _findRemoteJobForSubscriber(
        accountNumber: accountNumber,
        username: username,
      );
      if (remote != null) {
        final remoteAppId = remote.applicationId;
        if (remoteAppId != null &&
            !triedAppIds.contains(remoteAppId.toLowerCase())) {
          triedAppIds.add(remoteAppId.toLowerCase());
          final photo = await fetchByApplicationId(remoteAppId);
          if (photo != null && photo.hasPhoto) return photo;
        }
        if (remote.inlineHouseFront != null &&
            remote.inlineHouseFront!.hasPhoto) {
          return remote.inlineHouseFront;
        }
        if (remote.id != null && remote.hasRawHouseFront) {
          final joRes = await _safeGet('/JobOrders/${remote.id}/GetJobOrderImage');
          final joMap = _unwrapMap(joRes.data);
          if (joMap != null) {
            final joPhoto = _extractHouseFront(joMap);
            if (joPhoto != null && joPhoto.hasPhoto) {
              return joPhoto;
            }
          }
        }
      }
    }

    if (cleanAcct.isNotEmpty &&
        !triedAppIds.contains(cleanAcct.toLowerCase())) {
      final photo = await fetchByApplicationId(cleanAcct);
      if (photo != null && photo.hasPhoto) return photo;
    }

    return null;
  }
}
