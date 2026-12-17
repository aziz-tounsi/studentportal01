import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/ai_data_provider.dart';
import '../screens/absences/absence_detail_screen.dart';
import '../screens/absences/absences_screen.dart';
import '../screens/contact/contact_screen.dart';
import '../screens/documents/documents_screen.dart';
import '../screens/emploi/emploi_screen.dart' as emploi;
import '../screens/messages/messages_screen.dart' as legacy_messages;
import '../screens/mon_solde/mon_solde_screen.dart';
import '../screens/note_info/note_info_screen.dart';
import '../screens/resultats/resultats_screen.dart' as resultats;
import 'announcements_provider.dart';
import 'avatar_provider.dart';
import 'course_provider.dart';
import 'nav_bar_provider.dart';
import 'school_provider.dart';
import 'student_context_provider.dart' as ctx;
import 'suggestions_provider.dart';

/// Invalidates every student/school-scoped Riverpod provider so no cached
/// `.valueOrNull` or state from a previous student or school ever renders
/// across account switches, logouts, or forced revocations.
void invalidateAllTenantProviders(WidgetRef ref) {
  ref.invalidate(schoolProvider);
  ref.invalidate(avatarProvider);

  // Core student context & academic providers
  ref.invalidate(ctx.studentContextProvider);
  ref.invalidate(ctx.semestersProvider);
  ref.invalidate(ctx.selectedSemesterNumberProvider);
  ref.invalidate(ctx.curriculumProvider);
  ref.invalidate(ctx.timetableProvider);
  ref.invalidate(ctx.absencesDataProvider);
  ref.invalidate(ctx.resultsDataProvider);
  ref.invalidate(ctx.paymentsDataProvider);

  // Announcements, notifications & class messages
  ref.invalidate(globalAnnouncementsProvider);
  ref.invalidate(classMessagesProvider);
  ref.invalidate(allAnnouncementsProvider);
  ref.invalidate(readAnnouncementsProvider);
  ref.invalidate(notificationsRefreshingProvider);
  ref.invalidate(messagesRefreshingProvider);

  // Suggestions
  ref.invalidate(suggestionsProvider);
  ref.invalidate(suggestionsRefreshingProvider);

  // Documents
  ref.invalidate(allStudentDocumentsProvider);
  ref.invalidate(documentsProvider);
  ref.invalidate(readDocumentsProvider);
  ref.invalidate(docsSemesterProvider);

  // Courses
  ref.invalidate(coursesProvider);
  ref.invalidate(courseDetailProvider);
  ref.invalidate(subjectsProvider);
  ref.invalidate(teachersProvider);
  ref.invalidate(courseCountProvider);
  ref.invalidate(coursesFilterProvider);
  ref.invalidate(filteredCoursesProvider);

  // Absences
  ref.invalidate(absencesSemestersProvider);
  ref.invalidate(absencesProvider);
  ref.invalidate(absencesTrimesterProvider);
  ref.invalidate(absencesSearchProvider);
  ref.invalidate(absencesRefreshingProvider);
  ref.invalidate(absenceDetailProvider);

  // Timetable (Emploi)
  ref.invalidate(emploi.emploiSemesterProvider);
  ref.invalidate(emploi.emploiTypeProvider);
  ref.invalidate(emploi.emploiRefreshingProvider);
  ref.invalidate(emploi.isExamPeriodProvider);
  ref.invalidate(emploi.timetableProvider);

  // Payments (Mon Solde)
  ref.invalidate(soldeSemesterProvider);
  ref.invalidate(soldeRefreshingProvider);
  ref.invalidate(monSoldeSemestersProvider);
  ref.invalidate(academicYearDatesProvider);
  ref.invalidate(pricingFallbackProvider);

  // Results
  ref.invalidate(resultats.currentEnrollmentProvider);
  ref.invalidate(resultats.semestersProvider);
  ref.invalidate(resultats.resultatsSemesterProvider);
  ref.invalidate(resultats.resultatsRefreshingProvider);
  ref.invalidate(resultats.gradesProvider);

  // Note Info, Contact, Legacy Messages, AI Snapshot
  ref.invalidate(noteInfoNotifierProvider);
  ref.invalidate(noteInfoProvider);
  ref.invalidate(contactInfoProvider);
  ref.invalidate(legacy_messages.messagesNotifierProvider);
  ref.invalidate(studentAISnapshotProvider);

  // Shell / home UI ephemeral states
  ref.invalidate(homeScrollOffsetProvider);
  ref.invalidate(studentCardExpandedProvider);
  ref.invalidate(timetableExpandedProvider);
  ref.invalidate(navBarHiddenProvider);
  ref.invalidate(sideDrawerOpenProvider);
}
