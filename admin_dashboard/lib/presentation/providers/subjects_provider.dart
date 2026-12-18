import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/supabase_config.dart';
import '../../data/models/school_models.dart';
import 'auth_provider.dart';

class SubjectsState {
  final List<SubjectModel> subjects;
  final String searchQuery;
  SubjectsState({this.subjects = const [], this.searchQuery = ''});

  List<SubjectModel> get filtered => searchQuery.isEmpty ? subjects : subjects.where((s) => s.name.toLowerCase().contains(searchQuery.toLowerCase()) || (s.code?.toLowerCase().contains(searchQuery.toLowerCase()) ?? false)).toList();

  SubjectsState copyWith({List<SubjectModel>? subjects, String? searchQuery}) =>
    SubjectsState(subjects: subjects ?? this.subjects, searchQuery: searchQuery ?? this.searchQuery);
}

class SubjectsNotifier extends AsyncNotifier<SubjectsState> {
  @override
  Future<SubjectsState> build() async {
    final tenant = ref.watch(authTenantProvider);
    final schoolId = tenant.schoolId;
    if (!tenant.isAuthenticated || schoolId == null || schoolId.isEmpty) {
      return SubjectsState();
    }
    return _load(schoolId);
  }

  String _requireSchoolId() {
    final tenant = ref.read(authTenantProvider);
    final schoolId = tenant.schoolId;
    if (!tenant.isAuthenticated || schoolId == null || schoolId.isEmpty) {
      throw Exception('Session ou établissement non disponible');
    }
    return schoolId;
  }

  Future<SubjectsState> _load(String schoolId) async {
    final data = await SupabaseConfig.client
        .from('subjects')
        .select()
        .eq('school_id', schoolId)
        .order('name');

    return SubjectsState(subjects: (data as List).map((e) => SubjectModel.fromJson(e)).toList());
  }

  void setSearch(String query) {
    state.whenData((s) => state = AsyncData(s.copyWith(searchQuery: query)));
  }

  Future<void> create({required String name, String? code, String? description}) async {
    final schoolId = _requireSchoolId();
    await SupabaseConfig.client.from('subjects').insert({
      'school_id': schoolId,
      'name': name,
      'code': code,
      'description': description,
    });
    ref.invalidateSelf();
  }

  Future<void> updateSubject({required String id, required String name, String? code, String? description}) async {
    final schoolId = _requireSchoolId();
    final previous = state.value;
    state.whenData((s) {
      final updated = s.subjects.map((sub) {
        if (sub.id == id) {
          return sub.copyWith(name: name, code: code, description: description);
        }
        return sub;
      }).toList();
      state = AsyncData(s.copyWith(subjects: updated));
    });

    try {
      await SupabaseConfig.client
          .from('subjects')
          .update({'name': name, 'code': code, 'description': description})
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> delete(String id) async {
    final schoolId = _requireSchoolId();
    final previous = state.value;
    state.whenData((s) {
      final updated = s.subjects.where((sub) => sub.id != id).toList();
      state = AsyncData(s.copyWith(subjects: updated));
    });

    try {
      await SupabaseConfig.client
          .from('subjects')
          .delete()
          .eq('id', id)
          .eq('school_id', schoolId);
    } catch (e) {
      if (previous != null) state = AsyncData(previous);
      rethrow;
    }
  }
}

final subjectsProvider = AsyncNotifierProvider<SubjectsNotifier, SubjectsState>(SubjectsNotifier.new);