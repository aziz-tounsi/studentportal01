import 'package:flutter_test/flutter_test.dart';
import 'package:student_portal/core/services/notification_service.dart';

void main() {
  group('LocalNotificationService routing & token helpers', () {
    test('buildTargetRoute resolves routes for push tables and explicit URLs', () {
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'announcements_global',
          recordId: 'ann-1',
        ),
        '/notifications?id=ann-1',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'announcements_class',
          recordId: 'msg-2',
        ),
        '/messages?id=msg-2',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          route: '/messages?tab=warnings',
          recordId: 'msg-3',
        ),
        '/messages?tab=warnings&id=msg-3',
      );
      expect(
        LocalNotificationService.buildTargetRoute(
          table: 'grades',
        ),
        '/resultats',
      );
    });

    test('selectDeviceTokenForRemoval scopes deletion to this device token only', () {
      expect(
        LocalNotificationService.selectDeviceTokenForRemoval(
          userId: 'user-a',
          liveToken: 'live-fcm-1',
          cachedToken: 'cached-fcm-0',
          cachedUserId: 'user-a',
        ),
        'live-fcm-1',
      );

      expect(
        LocalNotificationService.selectDeviceTokenForRemoval(
          userId: 'user-a',
          liveToken: null,
          cachedToken: 'cached-fcm-0',
          cachedUserId: 'user-a',
        ),
        'cached-fcm-0',
      );

      expect(
        LocalNotificationService.selectDeviceTokenForRemoval(
          userId: 'user-a',
          liveToken: null,
          cachedToken: 'other-user-token',
          cachedUserId: 'user-b',
        ),
        isNull,
      );

      expect(
        LocalNotificationService.selectDeviceTokenForRemoval(
          userId: 'user-a',
          liveToken: '',
          cachedToken: null,
          cachedUserId: 'user-a',
        ),
        isNull,
      );
    });

    test('retryDelayForAttempt provides bounded backoff sequence', () {
      expect(
        LocalNotificationService.retryDelayForAttempt(0),
        const Duration(seconds: 5),
      );
      expect(
        LocalNotificationService.retryDelayForAttempt(1),
        const Duration(seconds: 15),
      );
      expect(
        LocalNotificationService.retryDelayForAttempt(2),
        const Duration(seconds: 30),
      );
      expect(
        LocalNotificationService.retryDelayForAttempt(3),
        const Duration(seconds: 60),
      );
      expect(LocalNotificationService.retryDelayForAttempt(4), isNull);
    });
  });
}
