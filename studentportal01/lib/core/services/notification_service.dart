import 'dart:async';
import 'dart:io' show File, Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/firebase_options.dart';
import '../router/app_router.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      } catch (_) {
        if (Firebase.apps.isEmpty) {
          await Firebase.initializeApp();
        }
      }
    }
    debugPrint('Handling a background message: ${message.messageId}');
  } catch (e) {
    debugPrint('Background message handler error: $e');
  }
}

class LocalNotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  static const MethodChannel _apnsChannel = MethodChannel('com.studentportal.apns');
  static const String _lastFcmTokenKey = 'last_synced_fcm_token';
  static const String _lastFcmTokenUserKey = 'last_synced_fcm_user_id';
  static const List<int> _retryDelaysSeconds = [5, 15, 30, 60];

  static bool _isInitialized = false;
  static bool _permissionsRequested = false;
  static bool get hasRequestedPermissions => _permissionsRequested;
  static bool _apnsHandlerBound = false;
  static StreamSubscription<String>? _tokenRefreshSub;
  static Future<void>? _syncInFlight;
  static String? _syncInFlightUserId;
  static String? _activeUserId;
  static String? _lastSyncedToken;
  static String? _lastSyncedUserId;
  static Timer? _tokenRetryTimer;
  static final Map<String, DateTime> _recentNotifications = {};

  static int stableNotificationId(String key) => key.hashCode & 0x7fffffff;

  /// Safely resolves the target in-app route, including specific item ID
  static String? buildTargetRoute({
    String? route,
    String? table,
    String? recordId,
  }) {
    if (route != null && route.isNotEmpty) {
      if (recordId != null && recordId.isNotEmpty && !route.contains('id=')) {
        return route.contains('?') ? '$route&id=$recordId' : '$route?id=$recordId';
      }
      return route;
    }
    if (table != null && table.isNotEmpty) {
      final suffix = (recordId != null && recordId.isNotEmpty) ? '?id=$recordId' : '';
      switch (table) {
        case 'announcements_global':
          return '/notifications$suffix';
        case 'announcements_class':
        case 'announcements':
          return '/messages$suffix';
        case 'documents':
          return '/documents$suffix';
        case 'suggestions':
        case 'suggestion_replies':
          return '/suggestions$suffix';
        case 'absences':
          return '/absences$suffix';
        case 'grades':
        case 'student_grades':
          return '/resultats';
        case 'payments':
        case 'payment_plans':
          return '/mon-solde';
        case 'timetable_slots':
        case 'timetables':
          return '/emploi';
        default:
          break;
      }
    }
    return null;
  }

  /// Cleanly navigates using GoRouter to properly switch the ShellRoute and highlight the tab
  static void navigateToRoute(String? targetRoute) {
    if (targetRoute == null || targetRoute.isEmpty) return;
    try {
      final ctx = rootNavigatorKey.currentContext;
      if (ctx != null) {
        dismissAllOverlaysAndPopups();
        GoRouter.of(ctx).go(targetRoute);
      }
    } catch (e) {
      debugPrint('Error navigating from notification to $targetRoute: $e');
    }
  }

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'student_portal_alerts_v2',
    'Student Portal Notifications',
    description: 'Notifications for announcements, messages, and document updates.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    enableLights: true,
    showBadge: true,
  );

  static bool get isFirebaseAvailable =>
      !kIsWeb && Firebase.apps.isNotEmpty;

  static Future<void> init() async {
    if (_isInitialized) return;

    try {
      if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
        return;
      }

      // 1. Initialize Firebase Core
      try {
        if (Firebase.apps.isEmpty) {
          await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          );
        }
        if (Firebase.apps.isNotEmpty) {
          FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
        }
      } catch (e) {
        try {
          if (Firebase.apps.isEmpty) {
            await Firebase.initializeApp();
          }
          if (Firebase.apps.isNotEmpty) {
            FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
          }
        } catch (e2) {
          debugPrint('Firebase.initializeApp warning/error: $e / $e2');
        }
      }

      // 2. Initialize Local Notifications Plugin
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        // Never prompt before runApp (blocks the iOS launch screen);
        // MainShellScreen calls requestPermissions() once the UI is visible.
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
        defaultPresentAlert: true,
        defaultPresentSound: true,
        defaultPresentBadge: true,
        defaultPresentBanner: true,
        defaultPresentList: true,
      );

      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: iosInit,
      );

      await _notificationsPlugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = response.payload;
          if (payload != null && payload.isNotEmpty) {
            navigateToRoute(payload);
          }
        },
      );

      // 3. Create Android notification channel
      if (Platform.isAndroid) {
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(_channel);
      }

      // 4. Configure Firebase messaging listeners (if Firebase is initialized)
      _ensureApnsChannelBound();
      if (isFirebaseAvailable) {
        try {
          // Keep iOS native FCM presentation alerts off because showNotification presents unified OS alerts deduplicated with Realtime
          await FirebaseMessaging.instance
              .setForegroundNotificationPresentationOptions(
            alert: false,
            badge: true,
            sound: false,
          );

        // Foreground notification handling -> post single native phone OS notification
        FirebaseMessaging.onMessage.listen((RemoteMessage message) {
          final notification = message.notification;
          final title = notification?.title ??
              message.data['title']?.toString() ??
              'Nouvelle notification';
          final body =
              notification?.body ?? message.data['body']?.toString() ?? '';
          final route = message.data['route']?.toString();
          final table = message.data['table']?.toString();
          final recordId = message.data['record_id']?.toString();
          final imageUrl =
              notification?.android?.imageUrl ??
              notification?.apple?.imageUrl ??
              message.data['image_url']?.toString() ??
              message.data['imageUrl']?.toString();
          final resolvedRoute = buildTargetRoute(
            route: route,
            table: table,
            recordId: recordId,
          );
          final dedupKey = (table != null &&
                  table.isNotEmpty &&
                  recordId != null &&
                  recordId.isNotEmpty)
              ? '$table:$recordId'
              : null;

          showNotification(
            id: stableNotificationId(dedupKey ?? '$title|$body|${resolvedRoute ?? ''}'),
            title: title,
            body: body.isNotEmpty ? body : 'Nouvelle notification disponible',
            routePayload: resolvedRoute,
            dedupKey: dedupKey,
            imageUrl: imageUrl,
          );
        });

        // App opened from background via notification tap
        FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
          final route = message.data['route']?.toString();
          final table = message.data['table']?.toString();
          final recordId = message.data['record_id']?.toString();
          final resolvedRoute = buildTargetRoute(
            route: route,
            table: table,
            recordId: recordId,
          );
          if (resolvedRoute != null && resolvedRoute.isNotEmpty) {
            navigateToRoute(resolvedRoute);
          }
        });

        // Check if opened from completely terminated state
        final initialMessage = await FirebaseMessaging.instance
            .getInitialMessage()
            .timeout(const Duration(seconds: 3), onTimeout: () => null);
        if (initialMessage != null) {
          final route = initialMessage.data['route']?.toString();
          final table = initialMessage.data['table']?.toString();
          final recordId = initialMessage.data['record_id']?.toString();
          final resolvedRoute = buildTargetRoute(
            route: route,
            table: table,
            recordId: recordId,
          );
          if (resolvedRoute != null && resolvedRoute.isNotEmpty) {
            Future.delayed(const Duration(milliseconds: 600), () {
              navigateToRoute(resolvedRoute);
            });
          }
          }
        } catch (e) {
          debugPrint('Firebase messaging listener setup error: $e');
        }
      }

      _isInitialized = true;
    } catch (e) {
      debugPrint('LocalNotificationService initialization skipped/error: $e');
    }
  }

  /// Request OS notification permissions safely once the Activity window is ready
  static Future<void> requestPermissions() async {
    if (kIsWeb || _permissionsRequested) return;
    _permissionsRequested = true;

    try {
      if (!_isInitialized) {
        await init();
      }

      if (Platform.isAndroid) {
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (Platform.isIOS) {
        await _notificationsPlugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }

      if (isFirebaseAvailable) {
        await FirebaseMessaging.instance.requestPermission(
          alert: true,
          announcement: false,
          badge: true,
          carPlay: false,
          criticalAlert: false,
          provisional: false,
          sound: true,
        );
      }
    } catch (e) {
      debugPrint('Notification permission request error: $e');
    }
  }

  static void _ensureApnsChannelBound() {
    if (kIsWeb || !Platform.isIOS || _apnsHandlerBound) return;
    _apnsHandlerBound = true;
    _apnsChannel.setMethodCallHandler((call) async {
      if (call.method == 'onApnsTokenRegistered') {
        final uid = _activeUserId ??
            Supabase.instance.client.auth.currentSession?.user.id;
        if (uid != null && uid.isNotEmpty) {
          unawaited(syncDeviceToken(uid));
        }
      }
    });
  }

  static void _scheduleTokenRetry(String userId, int attempt) {
    if (attempt >= _retryDelaysSeconds.length) return;
    if (_activeUserId != userId) return;
    _tokenRetryTimer?.cancel();
    _tokenRetryTimer = Timer(
      Duration(seconds: _retryDelaysSeconds[attempt]),
      () {
        if (_activeUserId == userId) {
          unawaited(syncDeviceToken(userId, retryAttempt: attempt + 1));
        }
      },
    );
  }

  static Future<void> _attachTokenRefreshListener(String userId) async {
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub =
        // ignore: deprecated_member_use
        FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      if (newToken.isEmpty || _activeUserId != userId) return;
      try {
        await _upsertFcmToken(userId, newToken);
        debugPrint('FCM token refreshed & synced for user $userId');
      } catch (e) {
        debugPrint('FCM token refresh sync error: $e');
      }
    });
  }

  static Future<void> _upsertFcmToken(String userId, String token) async {
    if (token.isEmpty || userId.isEmpty) return;
    if (_activeUserId != null && _activeUserId != userId) return;
    final sessionUserId = Supabase.instance.client.auth.currentSession?.user.id;
    if (sessionUserId != userId) return;

    await Supabase.instance.client.from('user_fcm_tokens').upsert({
      'user_id': userId,
      'token': token,
      'device_type': Platform.isIOS ? 'ios' : 'android',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,token');

    _lastSyncedToken = token;
    _lastSyncedUserId = userId;
    _tokenRetryTimer?.cancel();
    _tokenRetryTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastFcmTokenKey, token);
      await prefs.setString(_lastFcmTokenUserKey, userId);
    } catch (_) {}
  }

  @visibleForTesting
  static String? selectDeviceTokenForRemoval({
    required String userId,
    String? liveToken,
    String? cachedToken,
    String? cachedUserId,
  }) {
    if (liveToken != null && liveToken.isNotEmpty) return liveToken;
    if (cachedUserId == userId &&
        cachedToken != null &&
        cachedToken.isNotEmpty) {
      return cachedToken;
    }
    return null;
  }

  @visibleForTesting
  static Duration? retryDelayForAttempt(int attempt) {
    if (attempt < 0 || attempt >= _retryDelaysSeconds.length) return null;
    return Duration(seconds: _retryDelaysSeconds[attempt]);
  }

  /// Synchronize the student's device token with Supabase
  static Future<void> syncDeviceToken(
    String userId, {
    int retryAttempt = 0,
  }) async {
    if (kIsWeb || userId.isEmpty) return;
    if (_activeUserId != userId) {
      _tokenRetryTimer?.cancel();
      _tokenRetryTimer = null;
    }
    _activeUserId = userId;

    if (_syncInFlight != null && _syncInFlightUserId == userId) {
      return _syncInFlight!;
    }

    final previousSync = _syncInFlight;
    final completer = Completer<void>();
    _syncInFlightUserId = userId;
    _syncInFlight = completer.future;

    () async {
      if (previousSync != null) {
        try {
          await previousSync;
        } catch (_) {}
      }
      try {
        await _syncDeviceTokenInternal(userId, retryAttempt: retryAttempt);
      } finally {
        if (identical(_syncInFlight, completer.future)) {
          _syncInFlight = null;
          _syncInFlightUserId = null;
        }
        completer.complete();
      }
    }();

    return completer.future;
  }

  static Future<void> _syncDeviceTokenInternal(
    String userId, {
    int retryAttempt = 0,
  }) async {
    try {
      if (kIsWeb || _activeUserId != userId) return;
      final sessionUserId =
          Supabase.instance.client.auth.currentSession?.user.id;
      if (sessionUserId != null && sessionUserId != userId) {
        return;
      }

      if (!_isInitialized) {
        await init();
      }

      if (!isFirebaseAvailable) {
        debugPrint(
          'Firebase not available on this device; skipping FCM token sync',
        );
        return;
      }

      // Always keep onTokenRefresh active so late APNs/FCM issuance syncs automatically.
      await _attachTokenRefreshListener(userId);

      String? token;
      if (Platform.isIOS) {
        _ensureApnsChannelBound();
        String? apnsToken;
        try {
          apnsToken = await FirebaseMessaging.instance.getAPNSToken();
        } catch (e) {
          debugPrint('[APNS] initial getAPNSToken error: $e');
        }

        if (apnsToken == null) {
          try {
            // Under iOS UIScene, launch registration can race plugin/Firebase init.
            await _apnsChannel.invokeMethod<String>(
              'registerForRemoteNotifications',
            );
          } catch (_) {}

          for (int i = 0; i < 6; i++) {
            if (_activeUserId != userId) return;
            await Future.delayed(const Duration(milliseconds: 750));
            try {
              apnsToken = await FirebaseMessaging.instance.getAPNSToken();
              if (apnsToken != null) break;
            } catch (e) {
              debugPrint('[APNS] getAPNSToken attempt $i: $e');
            }
          }
        }

        if (apnsToken == null) {
          debugPrint(
            '[APNS] APNs token not ready yet (attempt $retryAttempt); scheduling retry.',
          );
          _scheduleTokenRetry(userId, retryAttempt);
          return;
        }

        try {
          // ignore: deprecated_member_use
          token = await FirebaseMessaging.instance.getToken().timeout(
            const Duration(seconds: 10),
            onTimeout: () => null,
          );
        } catch (e) {
          debugPrint('[FCM] iOS getToken error: $e');
        }
      } else {
        // ignore: deprecated_member_use
        token = await FirebaseMessaging.instance.getToken().timeout(
          const Duration(seconds: 8),
          onTimeout: () => null,
        );
      }

      if (token != null && token.isNotEmpty) {
        await _upsertFcmToken(userId, token);
        debugPrint('FCM token synchronized for user $userId');
      } else {
        debugPrint('FCM token is null/empty for user $userId (attempt $retryAttempt)');
        _scheduleTokenRetry(userId, retryAttempt);
      }
    } catch (e) {
      debugPrint('FCM token sync error: $e');
      _scheduleTokenRetry(userId, retryAttempt);
    }
  }

  /// Removes this device's FCM token row for [userId] on logout / account switch.
  static Future<void> removeDeviceTokenForUser(String userId) async {
    if (kIsWeb || userId.isEmpty) return;
    try {
      if (_activeUserId == userId) {
        _activeUserId = null;
      }
      _tokenRetryTimer?.cancel();
      _tokenRetryTimer = null;
      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = null;

      String? liveToken;
      if (isFirebaseAvailable) {
        try {
          if (!Platform.isIOS ||
              await FirebaseMessaging.instance.getAPNSToken() != null) {
            // ignore: deprecated_member_use
            liveToken = await FirebaseMessaging.instance.getToken().timeout(
              const Duration(seconds: 3),
              onTimeout: () => null,
            );
          }
        } catch (_) {}
      }

      String? cachedToken = _lastSyncedToken;
      String? cachedUserId = _lastSyncedUserId;
      if (cachedToken == null || cachedToken.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          cachedToken = prefs.getString(_lastFcmTokenKey);
          cachedUserId = prefs.getString(_lastFcmTokenUserKey);
        } catch (_) {}
      }

      final resolvedToken = selectDeviceTokenForRemoval(
        userId: userId,
        liveToken: liveToken,
        cachedToken: cachedToken,
        cachedUserId: cachedUserId,
      );

      if (_lastSyncedUserId == userId) {
        _lastSyncedToken = null;
        _lastSyncedUserId = null;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_lastFcmTokenUserKey) == userId) {
          await prefs.remove(_lastFcmTokenKey);
          await prefs.remove(_lastFcmTokenUserKey);
        }
      } catch (_) {}

      if (resolvedToken == null || resolvedToken.isEmpty) {
        debugPrint(
          'Skipping FCM token deletion for $userId (this device token is unavailable)',
        );
        return;
      }

      await Supabase.instance.client
          .from('user_fcm_tokens')
          .delete()
          .eq('user_id', userId)
          .eq('token', resolvedToken)
          .timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('FCM token removal note: $e');
    }
  }

  /// Clears in-memory deduplication history and active OS notifications for the previous session.
  static void clearSessionAlerts() {
    _activeUserId = null;
    _tokenRetryTimer?.cancel();
    _tokenRetryTimer = null;
    _recentNotifications.clear();
    if (kIsWeb || !_isInitialized) return;
    unawaited(
      Future.sync(() => _notificationsPlugin.cancelAll()).catchError((_) {}),
    );
  }

  /// Returns true if [url] (or optional [fileName]/[mimeType]) refers to an image.
  static bool isImageUrl(String? url, {String? fileName, String? mimeType}) {
    if (url == null || url.trim().isEmpty) return false;
    final cleanUrl = url.trim().toLowerCase();
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      return false;
    }
    if (mimeType != null && mimeType.toLowerCase().startsWith('image/')) {
      return true;
    }
    bool hasImageExt(String val) {
      final base = val.split('?').first.split('#').first.toLowerCase();
      return base.endsWith('.png') ||
          base.endsWith('.jpg') ||
          base.endsWith('.jpeg') ||
          base.endsWith('.webp') ||
          base.endsWith('.gif') ||
          base.endsWith('.bmp') ||
          base.endsWith('.heic');
    }
    return hasImageExt(cleanUrl) ||
        (fileName != null && hasImageExt(fileName));
  }

  static Future<String?> _downloadNotificationImage(String imageUrl) async {
    try {
      if (kIsWeb || imageUrl.trim().isEmpty) return null;
      final uri = Uri.tryParse(imageUrl.trim());
      if (uri == null ||
          (!uri.isScheme('http') && !uri.isScheme('https'))) {
        return null;
      }
      final tempDir = await getTemporaryDirectory();
      final extCandidate =
          uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'img.jpg';
      final dotIdx = extCandidate.lastIndexOf('.');
      final ext = (dotIdx != -1 && dotIdx >= extCandidate.length - 5)
          ? extCandidate.substring(dotIdx).toLowerCase()
          : '.jpg';
      final file = File(
        '${tempDir.path}/notif_img_${stableNotificationId(imageUrl)}$ext',
      );
      if (await file.exists() && await file.length() > 0) {
        return file.path;
      }
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        await file.writeAsBytes(response.bodyBytes, flush: true);
        return file.path;
      }
    } catch (e) {
      debugPrint('Notification image download skipped: $e');
    }
    return null;
  }

  static Future<void> showNotification({
    int id = 0,
    required String title,
    required String body,
    String? routePayload,
    String? dedupKey,
    String? imageUrl,
  }) async {
    try {
      if (kIsWeb) return;
      final now = DateTime.now();
      final key = (dedupKey != null && dedupKey.isNotEmpty)
          ? dedupKey
          : '$title|$body|${routePayload ?? ''}';
      final prev = _recentNotifications[key];
      if (prev != null && now.difference(prev).inSeconds < 20) {
        return;
      }
      _recentNotifications[key] = now;
      if (_recentNotifications.length > 30) {
        _recentNotifications.removeWhere(
          (_, ts) => now.difference(ts).inSeconds > 30,
        );
      }

      if (!_isInitialized) {
        await init();
      }

      String? localImagePath;
      if (imageUrl != null && imageUrl.trim().isNotEmpty) {
        localImagePath = await _downloadNotificationImage(imageUrl);
      }

      final BigPictureStyleInformation? bigPictureStyle =
          localImagePath != null
              ? BigPictureStyleInformation(
                  FilePathAndroidBitmap(localImagePath),
                  largeIcon: FilePathAndroidBitmap(localImagePath),
                  contentTitle: title,
                  summaryText: body,
                  hideExpandedLargeIcon: true,
                )
              : null;

      final androidDetails = AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.max,
        visibility: NotificationVisibility.public,
        playSound: true,
        enableVibration: true,
        enableLights: true,
        channelShowBadge: true,
        ticker: title,
        icon: '@mipmap/ic_launcher',
        largeIcon:
            localImagePath != null ? FilePathAndroidBitmap(localImagePath) : null,
        styleInformation: bigPictureStyle,
      );

      final iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
        presentBanner: true,
        presentList: true,
        interruptionLevel: InterruptionLevel.timeSensitive,
        attachments: localImagePath != null
            ? [DarwinNotificationAttachment(localImagePath)]
            : null,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );

      await _notificationsPlugin.show(
        id: id & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
        payload: routePayload,
      );
    } catch (e) {
      debugPrint('LocalNotificationService showNotification error: $e');
    }
  }
}

