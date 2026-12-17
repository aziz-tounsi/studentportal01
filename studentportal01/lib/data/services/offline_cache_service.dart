import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Offline Persistent Cache Service
/// Stores per-user/per-school enveloped payloads so one student or school can
/// never read cached entries belonging to another student or school.
class OfflineCacheService {
  static OfflineCacheService? _instance;
  static const String _ownerUserKey = 'cache_owner_user_id';
  static const String _ownerSchoolKey = 'cache_owner_school_id';
  static const String _unboundOwnerMarker = '__unbound__';
  static const int _envelopeVersion = 2;

  SharedPreferences? _prefs;
  String? _activeUserId;
  String? _activeSchoolId;

  OfflineCacheService._();

  static OfflineCacheService get instance =>
      _instance ??= OfflineCacheService._();

  String? get activeUserId => _activeUserId;
  String? get activeSchoolId => _activeSchoolId;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  SharedPreferences? get prefs => _prefs;

  String? _resolveCurrentIdentityUserId() {
    if (_activeUserId != null && _activeUserId!.isNotEmpty) {
      return _activeUserId;
    }
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) return uid;
    } catch (_) {}
    return null;
  }

  /// Synchronously binds the active authenticated identity and purges cache if
  /// stored owner belongs to another user or school.
  void enforceSessionOwnerSync(String? userId, {String? schoolId}) {
    final p = _prefs;
    if (p == null) {
      _activeUserId = userId;
      _activeSchoolId = schoolId;
      return;
    }

    final storedUid = p.getString(_ownerUserKey);
    final storedSid = p.getString(_ownerSchoolKey);
    final normalizedUid =
        (userId != null && userId.isNotEmpty) ? userId : null;
    final normalizedSid =
        (schoolId != null && schoolId.isNotEmpty) ? schoolId : null;

    if (normalizedUid == null) {
      _activeUserId = null;
      _activeSchoolId = null;
      _clearCacheKeysSync(p);
      p.remove(_ownerUserKey);
      p.remove(_ownerSchoolKey);
      return;
    }

    final userChanged = storedUid != null && storedUid != normalizedUid;
    final schoolChanged = normalizedSid != null &&
        storedSid != null &&
        storedSid.isNotEmpty &&
        storedSid != normalizedSid;

    if (userChanged || schoolChanged) {
      _clearCacheKeysSync(p);
    }

    _activeUserId = normalizedUid;
    _activeSchoolId = normalizedSid ?? (userChanged ? null : storedSid);
    p.setString(_ownerUserKey, normalizedUid);
    if (_activeSchoolId != null && _activeSchoolId!.isNotEmpty) {
      p.setString(_ownerSchoolKey, _activeSchoolId!);
    } else if (userChanged) {
      p.remove(_ownerSchoolKey);
    }
  }

  /// Ensures cache ownership matches [userId] (and optional [schoolId]).
  /// Clears all cached entries if ownership changed or no user is signed in.
  Future<void> bindSessionScope({
    required String? userId,
    String? schoolId,
  }) async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    _prefs = p;

    final storedUid = p.getString(_ownerUserKey);
    final storedSid = p.getString(_ownerSchoolKey);
    final normalizedUid =
        (userId != null && userId.isNotEmpty) ? userId : null;
    final normalizedSid =
        (schoolId != null && schoolId.isNotEmpty) ? schoolId : null;

    if (normalizedUid == null) {
      await clearAll();
      return;
    }

    final userChanged = storedUid != null && storedUid != normalizedUid;
    final schoolChanged = normalizedSid != null &&
        storedSid != null &&
        storedSid.isNotEmpty &&
        storedSid != normalizedSid;

    if (userChanged || schoolChanged) {
      await _clearCacheKeysAsync(p);
    }

    _activeUserId = normalizedUid;
    _activeSchoolId = normalizedSid ?? (userChanged ? null : storedSid);
    await p.setString(_ownerUserKey, normalizedUid);
    if (_activeSchoolId != null && _activeSchoolId!.isNotEmpty) {
      await p.setString(_ownerSchoolKey, _activeSchoolId!);
    } else if (userChanged) {
      await p.remove(_ownerSchoolKey);
    }
  }

  void _clearCacheKeysSync(SharedPreferences p) {
    final keys = p.getKeys().where((k) => k.startsWith('cache_')).toList();
    for (final k in keys) {
      p.remove(k);
    }
  }

  Future<void> _clearCacheKeysAsync(SharedPreferences p) async {
    final keys = p.getKeys().where((k) => k.startsWith('cache_')).toList();
    for (final k in keys) {
      await p.remove(k);
    }
  }

  Map<String, dynamic> _wrapEnvelope(
    dynamic data, {
    String? userId,
    String? schoolId,
  }) {
    final effectiveUid = (userId != null && userId.isNotEmpty)
        ? userId
        : (_resolveCurrentIdentityUserId() ?? _unboundOwnerMarker);
    final effectiveSid =
        (schoolId != null && schoolId.isNotEmpty) ? schoolId : _activeSchoolId;
    return <String, dynamic>{
      '__v': _envelopeVersion,
      '__uid': effectiveUid,
      '__sid': effectiveSid,
      'payload': data,
    };
  }

  dynamic _unwrapEnvelope(String key, SharedPreferences p) {
    final raw = p.getString('cache_$key');
    if (raw == null || raw.isEmpty) return null;

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      // Legacy unwrapped payload — purge immediately
      p.remove('cache_$key');
      return null;
    }

    final version = decoded['__v'];
    if (version != _envelopeVersion || !decoded.containsKey('payload')) {
      p.remove('cache_$key');
      return null;
    }

    final entryUid = decoded['__uid']?.toString();
    final entrySid = decoded['__sid']?.toString();
    final currentUid = _resolveCurrentIdentityUserId();

    if (currentUid != null) {
      if (entryUid != currentUid) {
        p.remove('cache_$key');
        return null;
      }
      if (_activeSchoolId != null &&
          _activeSchoolId!.isNotEmpty &&
          entrySid != null &&
          entrySid.isNotEmpty &&
          entrySid != _activeSchoolId) {
        p.remove('cache_$key');
        return null;
      }
    } else if (entryUid != _unboundOwnerMarker) {
      // No signed-in session bound -> never return another account's cache
      return null;
    }

    return decoded['payload'];
  }

  /// Saves a JSON-serializable Map or List to local storage wrapped in identity envelope.
  Future<bool> setJson(
    String key,
    dynamic data, {
    String? userId,
    String? schoolId,
  }) async {
    try {
      final p = _prefs ?? await SharedPreferences.getInstance();
      _prefs = p;
      final envelope = _wrapEnvelope(data, userId: userId, schoolId: schoolId);
      return await p.setString('cache_$key', jsonEncode(envelope));
    } catch (e) {
      debugPrint('OfflineCacheService.setJson error for key $key: $e');
      return false;
    }
  }

  /// Retrieves a Map from local storage only if it belongs to the active identity.
  Map<String, dynamic>? getMap(String key) {
    try {
      final p = _prefs;
      if (p == null) return null;
      final payload = _unwrapEnvelope(key, p);
      if (payload is Map<String, dynamic>) return payload;
      if (payload is Map) return Map<String, dynamic>.from(payload);
      return null;
    } catch (e) {
      debugPrint('OfflineCacheService.getMap error for key $key: $e');
      return null;
    }
  }

  /// Retrieves a List of dynamic items from local storage only if it belongs to active identity.
  List<dynamic>? getList(String key) {
    try {
      final p = _prefs;
      if (p == null) return null;
      final payload = _unwrapEnvelope(key, p);
      if (payload is List) return payload;
      return null;
    } catch (e) {
      debugPrint('OfflineCacheService.getList error for key $key: $e');
      return null;
    }
  }

  /// Retrieves a List of Maps from local storage only if it belongs to active identity.
  List<Map<String, dynamic>>? getListOfMaps(String key) {
    try {
      final list = getList(key);
      if (list == null) return null;
      return list
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (e) {
      debugPrint('OfflineCacheService.getListOfMaps error for key $key: $e');
      return null;
    }
  }

  /// Saves a boolean to local storage wrapped in identity envelope.
  Future<bool> setBool(
    String key,
    bool value, {
    String? userId,
    String? schoolId,
  }) async {
    try {
      final p = _prefs ?? await SharedPreferences.getInstance();
      _prefs = p;
      final envelope = _wrapEnvelope(value, userId: userId, schoolId: schoolId);
      return await p.setString('cache_$key', jsonEncode(envelope));
    } catch (e) {
      debugPrint('OfflineCacheService.setBool error for key $key: $e');
      return false;
    }
  }

  /// Retrieves a boolean from local storage only if it belongs to active identity.
  bool? getBool(String key) {
    try {
      final p = _prefs;
      if (p == null) return null;
      final payload = _unwrapEnvelope(key, p);
      if (payload is bool) return payload;
      return null;
    } catch (e) {
      debugPrint('OfflineCacheService.getBool error for key $key: $e');
      return null;
    }
  }

  /// Checks if a key exists in cache and belongs to active identity.
  bool has(String key) {
    final p = _prefs;
    if (p == null) return false;
    return _unwrapEnvelope(key, p) != null;
  }

  /// Removes a specific cached entry.
  Future<bool> remove(String key) async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    return await p.remove('cache_$key');
  }

  /// Clears all cached app data and resets bound owner identity.
  Future<void> clearAll() async {
    _activeUserId = null;
    _activeSchoolId = null;
    final p = _prefs ?? await SharedPreferences.getInstance();
    _prefs = p;
    await _clearCacheKeysAsync(p);
    await p.remove(_ownerUserKey);
    await p.remove(_ownerSchoolKey);
  }
}
