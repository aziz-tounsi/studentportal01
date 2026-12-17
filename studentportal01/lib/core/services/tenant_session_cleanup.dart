import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/services/offline_cache_service.dart';
import 'notification_service.dart';

/// Coordinates complete cross-layer account/tenant cleanup on cold-boot mismatch,
/// sign-out, account switch, or session revocation so zero cached data from a
/// previous student or school ever surfaces to another user.
class TenantSessionCleanup {
  TenantSessionCleanup._();

  static final List<VoidCallback> _memoryResetCallbacks = [];

  static void registerMemoryResetCallback(VoidCallback callback) {
    if (!_memoryResetCallbacks.contains(callback)) {
      _memoryResetCallbacks.add(callback);
    }
  }

  static void runMemoryResets() {
    for (final cb in List<VoidCallback>.from(_memoryResetCallbacks)) {
      try {
        cb();
      } catch (_) {}
    }
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    try {
      LocalNotificationService.clearSessionAlerts();
    } catch (_) {}
  }

  /// Synchronously removes all `cache_*` keys and user-scoped keys when an owner
  /// mismatch is detected before UI frames render.
  static void purgeSyncForMismatch() {
    try {
      OfflineCacheService.instance.enforceSessionOwnerSync(null);
      final prefs = OfflineCacheService.instance.prefs;
      if (prefs != null) {
        _removeUserPrefsSync(prefs);
      }
    } catch (_) {}
    runMemoryResets();
  }

  static void _removeUserPrefsSync(SharedPreferences prefs) {
    const prefixes = [
      'cache_',
      'avatar_preset_path_',
      'avatar_custom_path_',
      'read_announcements_ids_',
      'read_documents_ids_',
      'read_replied_suggestions_',
      'alerted_notification_ids_',
      'cached_student_first_name',
    ];
    for (final key in prefs.getKeys().toList()) {
      if (prefixes.any((p) => key.startsWith(p))) {
        prefs.remove(key);
      }
    }
  }

  /// Deletes all cached user/school artifacts across memory, SharedPreferences,
  /// AI chat disk files, cached image files, and optionally revokes the device FCM token.
  static Future<void> purgeAccountData({
    String? previousUserId,
    bool revokePushToken = false,
    bool preserveDevicePreferences = true,
  }) async {
    runMemoryResets();

    if (revokePushToken &&
        previousUserId != null &&
        previousUserId.isNotEmpty) {
      try {
        await LocalNotificationService.removeDeviceTokenForUser(
          previousUserId,
        );
      } catch (_) {}
    }

    try {
      await OfflineCacheService.instance.clearAll();
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!preserveDevicePreferences) {
        await prefs.clear();
      } else {
        for (final key in prefs.getKeys().toList()) {
          final isDeviceSetting = key == 'app_locale' ||
              key == 'app_theme_mode' ||
              key == 'biometric_lock_enabled' ||
              key == 'pythaone_device_fingerprint';
          if (!isDeviceSetting) {
            await prefs.remove(key);
          }
        }
      }
    } catch (_) {}

    if (!kIsWeb) {
      await _deleteConversationDiskCache();
      await _deleteImageDiskCache();
    }
  }

  static Future<void> _deleteConversationDiskCache() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final rootDir = Directory('${appDir.path}/nova_conversations');
      if (rootDir.existsSync()) {
        await rootDir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('TenantSessionCleanup AI disk cleanup note: $e');
    }
  }

  static Future<void> _deleteImageDiskCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final cachedImgDir = Directory('${tempDir.path}/libCachedImageData');
      if (cachedImgDir.existsSync()) {
        await cachedImgDir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('TenantSessionCleanup image cache cleanup note: $e');
    }
  }
}
