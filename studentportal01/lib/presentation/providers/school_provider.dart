import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/connectivity_service.dart';
import '../../data/models/school_model.dart';
import '../../data/services/offline_cache_service.dart';
import 'auth_provider.dart';

final schoolProvider = FutureProvider<SchoolModel?>((ref) {
  final scope = ref.watch(
    authProvider.select(
      (s) => (
        userId: s.user?.id,
        schoolId: s.user?.schoolId,
        configVersion: s.schoolConfigVersion,
      ),
    ),
  );
  if (scope.userId == null ||
      scope.schoolId == null ||
      scope.schoolId!.isEmpty) {
    return Future.value(null);
  }
  return _fetchSchool(scope.schoolId!);
});

void _precacheLogoUrl(String? logoUrl) {
  final trimmed = logoUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) return;
  try {
    CachedNetworkImageProvider(trimmed).resolve(ImageConfiguration.empty);
  } catch (_) {
    // Non-fatal in headless test bindings or offline mode.
  }
}

Future<SchoolModel?> _fetchSchool(String schoolId) async {
  final cacheKey = 'school_$schoolId';
  SchoolModel? readCachedSchool() {
    final cached = OfflineCacheService.instance.getMap(cacheKey);
    if (cached != null) {
      final school = SchoolModel.fromJson(cached);
      if (school.id == schoolId) {
        _precacheLogoUrl(school.logoUrl);
        return school;
      }
    }
    return null;
  }

  if (ConnectivityService.instance.isOffline) {
    final cached = readCachedSchool();
    if (cached != null) return cached;
  }

  try {
    final supabase = Supabase.instance.client;
    Map<String, dynamic>? response;
    try {
      response = await supabase
          .from('schools')
          .select('id, name, logo_url, address, phone, email, code, primary_color, secondary_color, bio, created_at')
          .eq('id', schoolId)
          .maybeSingle()
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      response = await supabase
          .from('schools')
          .select('id, name, logo_url, address, phone, email, code, primary_color, secondary_color, created_at')
          .eq('id', schoolId)
          .maybeSingle()
          .timeout(const Duration(seconds: 5));
    }
    if (response != null) {
      final school = SchoolModel.fromJson(response);
      if (school.id == schoolId) {
        OfflineCacheService.instance.setJson(
          cacheKey,
          school.toJson(),
          schoolId: schoolId,
        );
        _precacheLogoUrl(school.logoUrl);
        ConnectivityService.instance.reportNetworkSuccess();
        return school;
      }
    }
  } catch (e) {
    ConnectivityService.instance.reportNetworkError(e);
  }

  return readCachedSchool();
}
