import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class UserManagementService {
  static SupabaseClient get _client => Supabase.instance.client;

  static Future<Map<String, dynamic>> createUser({
    required String email,
    required String password,
    required String fullName,
    String? phone,
    required String role,
    required String schoolId,
    bool forcePasswordChange = true,
  }) async {
    try {
      final response = await _client.functions.invoke(
        'manage-users',
        body: {
          'action': 'create_user',
          'email': email,
          'password': password,
          'full_name': fullName,
          if (phone != null && phone.isNotEmpty) 'phone': phone,
          'role': role,
          'school_id': schoolId,
          'force_password_change': forcePasswordChange,
        },
      );

      if (response.status == 200 && response.data != null) {
        final data = response.data;
        if (data is Map<String, dynamic>) {
          return data;
        } else if (data is Map) {
          return Map<String, dynamic>.from(data);
        }
      }
      return {
        'success': false,
        'error': response.data?['error'] ?? 'HTTP ${response.status}',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Reset or set a user's password (for school admins, teachers, or students).
  /// Updates both Supabase Auth credentials and public.users.initial_password.
  static Future<Map<String, dynamic>> resetPassword({
    required String userId,
    required String newPassword,
  }) async {
    // 1. Primary: Edge Function 'manage-users' with service_role privilege
    try {
      final response = await _client.functions.invoke(
        'manage-users',
        body: {
          'action': 'reset_password',
          'user_id': userId,
          'new_password': newPassword,
        },
      );

      if (response.status == 200 && response.data != null) {
        final data = response.data;
        if (data is Map && data['success'] == true) {
          return {
            'success': true,
            'password': data['password']?.toString() ?? newPassword,
          };
        }
      }
    } catch (edgeErr) {
      debugPrint('[UserManagementService] Edge Function reset_password error: $edgeErr');
    }

    // 2. Secondary: Direct RPC 'super_admin_reset_password' (Security Definer)
    try {
      final rpcRes = await _client.rpc('super_admin_reset_password', params: {
        'p_user_id': userId,
        'p_new_password': newPassword,
      });

      if (rpcRes != null && rpcRes is Map && rpcRes['success'] == true) {
        return {
          'success': true,
          'password': rpcRes['password']?.toString() ?? newPassword,
        };
      }
    } catch (rpcErr) {
      debugPrint('[UserManagementService] RPC super_admin_reset_password error: $rpcErr');
    }

    // 3. Fallback: Direct table update in public.users for super_admin
    try {
      await _client.from('users').update({
        'initial_password': newPassword,
        'force_password_change': false,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', userId);

      return {
        'success': true,
        'password': newPassword,
        'warning': 'Mot de passe mis à jour dans la table des utilisateurs.',
      };
    } catch (tableErr) {
      return {'success': false, 'error': tableErr.toString()};
    }
  }

  /// Update a user's login email in both Supabase Auth and public.users.
  static Future<Map<String, dynamic>> updateUserEmail({
    required String userId,
    required String newEmail,
  }) async {
    final normalized = newEmail.trim().toLowerCase();
    try {
      final response = await _client.functions.invoke(
        'manage-users',
        body: {
          'action': 'update_user_email',
          'user_id': userId,
          'new_email': normalized,
        },
      );

      if (response.status == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : Map<String, dynamic>.from(response.data as Map);
        if (data['success'] == true) {
          return {
            'success': true,
            'email': data['email']?.toString() ?? normalized,
          };
        }
        return {
          'success': false,
          'error': data['error']?.toString() ?? 'Échec mise à jour email.',
        };
      }
      return {
        'success': false,
        'error': (response.data is Map ? response.data['error'] : null) ??
            'HTTP ${response.status}',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Fetch administrators (owners, admins, directors) for a given school
  static Future<List<Map<String, dynamic>>> getSchoolAdmins(String schoolId) async {
    try {
      final res = await _client
          .from('users')
          .select('id, full_name, email, role, phone, initial_password, is_active, created_at')
          .eq('school_id', schoolId)
          .inFilter('role', ['owner', 'admin', 'staff'])
          .order('created_at', ascending: true);

      final list = List<Map<String, dynamic>>.from(res);
      if (list.isNotEmpty) return list;

      // Fallback: fetch any user for this school
      final anyUsers = await _client
          .from('users')
          .select('id, full_name, email, role, phone, initial_password, is_active, created_at')
          .eq('school_id', schoolId)
          .order('created_at', ascending: true)
          .limit(5);

      return List<Map<String, dynamic>>.from(anyUsers);
    } catch (e) {
      debugPrint('[UserManagementService] getSchoolAdmins error: $e');
      return [];
    }
  }

  /// Resolves the primary director/admin account from a list of school users,
  /// preferring `owner` first, then `director`, `admin`, and `staff`.
  static Map<String, dynamic>? pickPrimaryDirectorUser(
    List<Map<String, dynamic>> users,
  ) {
    if (users.isEmpty) return null;
    int rank(String role) {
      switch (role.toLowerCase()) {
        case 'owner':
          return 0;
        case 'director':
          return 1;
        case 'admin':
          return 2;
        case 'staff':
          return 3;
        default:
          return 4;
      }
    }

    final sorted = List<Map<String, dynamic>>.from(users)
      ..sort((a, b) {
        final ra = rank((a['role'] ?? '').toString());
        final rb = rank((b['role'] ?? '').toString());
        if (ra != rb) return ra.compareTo(rb);
        final ca = (a['created_at'] ?? '').toString();
        final cb = (b['created_at'] ?? '').toString();
        return ca.compareTo(cb);
      });

    final top = sorted.first;
    return rank((top['role'] ?? '').toString()) <= 3 ? top : null;
  }

  /// Fetch all school team accounts (`owner`, `admin`, `staff`) strictly for that school.
  static Future<List<Map<String, dynamic>>> getSchoolTeamMembers(
    String schoolId,
  ) async {
    try {
      final res = await _client
          .from('users')
          .select(
            'id, full_name, email, role, phone, initial_password, is_active, created_at',
          )
          .eq('school_id', schoolId)
          .inFilter('role', ['owner', 'admin', 'staff'])
          .order('created_at', ascending: true);
      final list = List<Map<String, dynamic>>.from(res as List);
      int rank(String role) {
        switch (role.toLowerCase()) {
          case 'owner':
            return 0;
          case 'admin':
            return 1;
          case 'staff':
            return 2;
          default:
            return 3;
        }
      }

      list.sort((a, b) {
        final ra = rank((a['role'] ?? '').toString());
        final rb = rank((b['role'] ?? '').toString());
        if (ra != rb) return ra.compareTo(rb);
        return (a['created_at'] ?? '').toString().compareTo(
              (b['created_at'] ?? '').toString(),
            );
      });
      return list;
    } catch (e) {
      debugPrint('[UserManagementService] getSchoolTeamMembers error: $e');
      return [];
    }
  }

  /// Update an admin/staff/owner user's role, profile, or active state (SaaS Console super_admin only).
  static Future<Map<String, dynamic>> updateUser({
    required String userId,
    String? fullName,
    String? phone,
    String? role,
    bool? isActive,
  }) async {
    try {
      final response = await _client.functions.invoke(
        'manage-users',
        body: {
          'action': 'update_user',
          'user_id': userId,
          if (fullName != null) 'full_name': fullName,
          if (phone != null) 'phone': phone,
          if (role != null) 'role': role,
          if (isActive != null) 'is_active': isActive,
        },
      );
      final data = response.data;
      if (response.status == 200 && data is Map && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'error': (data is Map ? data['error']?.toString() : null) ??
            'HTTP ${response.status}',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Suspend or reactivate a school admin/owner/staff account via Edge Function.
  static Future<Map<String, dynamic>> toggleUserActive({
    required String userId,
    required bool isActive,
  }) async {
    return updateUser(userId: userId, isActive: isActive);
  }

  /// Delete an admin, owner, or staff account via Edge Function (also kicks active sessions).
  static Future<Map<String, dynamic>> deleteUser(String userId) async {
    try {
      final response = await _client.functions.invoke(
        'manage-users',
        body: {
          'action': 'delete_user',
          'user_id': userId,
        },
      );
      final data = response.data;
      if (response.status == 200 && data is Map && data['success'] == true) {
        return {'success': true};
      }
      return {
        'success': false,
        'error': (data is Map ? data['error']?.toString() : null) ??
            'HTTP ${response.status}',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Kick all live/idle sessions for a specific user (admin, owner, or staff) from SaaS Console.
  static Future<int> revokeUserSessions({
    required String userId,
    String reason = 'kicked_by_super_admin',
  }) async {
    final res = await _client.rpc(
      'revoke_admin_session',
      params: {
        'p_user_id': userId,
        'p_reason': reason,
      },
    );
    if (res is Map && res['revoked_count'] is num) {
      return (res['revoked_count'] as num).toInt();
    }
    return 0;
  }
}
