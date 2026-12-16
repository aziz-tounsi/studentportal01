import 'package:admin_dashboard/core/network/security_trace_http_client.dart';
import 'package:admin_dashboard/data/models/user_model.dart';
import 'package:admin_dashboard/presentation/providers/auth_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Admin school suspension guards', () {
    test('AdminAuthState.isSchoolSuspended detects inactive school and suspended/cancelled subscriptions for all roles including super_admin', () {
      final superAdminSchoolUser = UserModel(
        id: '39ddba32-96a0-4a09-ac4b-78716989e376',
        schoolId: '11111111-1111-1111-1111-111111111111',
        role: 'super_admin',
        fullName: 'Admin User',
        email: 'admin@isgc.dz',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );

      expect(
        AdminAuthState(
          isAuthenticated: true,
          user: superAdminSchoolUser,
          schoolIsActive: true,
          schoolSubscriptionStatus: 'active',
        ).isSchoolSuspended,
        isFalse,
      );
      expect(
        AdminAuthState(
          isAuthenticated: true,
          user: superAdminSchoolUser,
          schoolIsActive: false,
          schoolSubscriptionStatus: 'active',
        ).isSchoolSuspended,
        isTrue,
      );
      expect(
        AdminAuthState(
          isAuthenticated: true,
          user: superAdminSchoolUser,
          schoolIsActive: true,
          schoolSubscriptionStatus: 'suspended',
        ).isSchoolSuspended,
        isTrue,
      );
      expect(
        AdminAuthState(
          isAuthenticated: true,
          user: superAdminSchoolUser,
          schoolIsActive: true,
          schoolSubscriptionStatus: 'cancelled',
        ).isSchoolSuspended,
        isTrue,
      );
    });

    test('SecurityTraceHttpClient.isRevocationResponseBody identifies PT401 and revocation guards', () {
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"PT401","message":"401: Unauthorized - Session has been revoked or school subscription is inactive."}',
        ),
        isTrue,
      );
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"P0001","message":"school subscription is inactive"}',
        ),
        isTrue,
      );
      expect(
        SecurityTraceHttpClient.isRevocationResponseBody(
          '{"code":"23505","message":"duplicate key value violates unique constraint"}',
        ),
        isFalse,
      );
    });

    test('SecurityTraceHttpClient triggers onForceDisconnect on 401/PT401 REST errors but ignores /auth/v1/ login errors', () async {
      final reasons = <String>[];
      final mockInner = MockClient((request) async {
        if (request.url.path.contains('/auth/v1/')) {
          return http.Response('{"error":"invalid_grant"}', 401);
        }
        if (request.url.path.contains('/rest/v1/rpc/log_telemetry')) {
          return http.Response('{"error":"forbidden"}', 403);
        }
        if (request.url.path.contains('/rest/v1/schools')) {
          return http.Response(
            '{"code":"PT401","message":"401: Unauthorized - Session has been revoked or school subscription is inactive."}',
            400,
          );
        }
        return http.Response('Unauthorized', 401);
      });

      final client = SecurityTraceHttpClient(
        appSurface: 'school_admin',
        innerClient: mockInner,
        onForceDisconnect: reasons.add,
      );

      await client.post(Uri.parse('https://example.supabase.co/auth/v1/token'));
      expect(reasons, isEmpty);

      await client.post(Uri.parse('https://example.supabase.co/rest/v1/rpc/log_telemetry'));
      expect(reasons, isEmpty);

      final rest400 = await client.get(Uri.parse('https://example.supabase.co/rest/v1/schools'));
      expect(rest400.statusCode, 400);
      expect(rest400.body, contains('PT401'));
      expect(reasons, hasLength(1));

      await client.get(Uri.parse('https://example.supabase.co/rest/v1/users'));
      expect(reasons, hasLength(2));
    });
  });
}
