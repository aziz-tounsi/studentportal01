-- ==============================================================================
-- Migration 066: System-Wide RLS InitPlan Optimization & Hot Composite Indexes
-- ==============================================================================
-- Root cause of slowness across Classes & Admin Dashboard screens:
--   1. Migration 040/044/047/059/061/034/20250113 call SECURITY DEFINER helpers
--      (get_user_school_id, get_user_role, is_super_admin, is_school_admin,
--      is_current_user_access_active, auth.uid) directly in RLS expressions.
--      PostgreSQL cannot inline SECURITY DEFINER functions, so they execute
--      per-row instead of once per statement.
--   2. Restrictive policies on timetable_slots & documents still called
--      is_current_user_access_active() per row (triggering thousands of checks on
--      schools & school_subscriptions).
--   3. Missing composite indexes on hot FKs and filter/sort columns across
--      enrollments, classes, users, curriculum, subject_offerings,
--      teacher_assignments, timetable_slots, announcements, suggestions,
--      documents, payments, and school_subscriptions.
-- ==============================================================================

-- 1. Safe index creation for hot query paths
DO $$
BEGIN
  -- school_subscriptions
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'school_subscriptions') THEN
    CREATE INDEX IF NOT EXISTS idx_school_subscriptions_school_status_created
      ON public.school_subscriptions(school_id, status, created_at DESC);
  END IF;

  -- enrollments
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'enrollments' AND column_name = 'school_id') THEN
    CREATE INDEX IF NOT EXISTS idx_enrollments_school_active_class_user
      ON public.enrollments(school_id, is_active, class_id, user_id);
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'enrollments' AND column_name = 'class_id') THEN
    CREATE INDEX IF NOT EXISTS idx_enrollments_class_active_user
      ON public.enrollments(class_id, is_active, user_id);
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'enrollments' AND column_name = 'user_id') THEN
    CREATE INDEX IF NOT EXISTS idx_enrollments_user_active
      ON public.enrollments(user_id, is_active);
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'enrollments' AND column_name = 'student_id') THEN
    CREATE INDEX IF NOT EXISTS idx_enrollments_student_active
      ON public.enrollments(student_id, is_active);
  END IF;

  -- classes
  CREATE INDEX IF NOT EXISTS idx_classes_school_active_name
    ON public.classes(school_id, is_active, name);
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'classes' AND column_name = 'niveau_id') THEN
    CREATE INDEX IF NOT EXISTS idx_classes_niveau_id ON public.classes(niveau_id);
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'classes' AND column_name = 'section_id') THEN
    CREATE INDEX IF NOT EXISTS idx_classes_section_id ON public.classes(section_id);
  END IF;

  -- users
  CREATE INDEX IF NOT EXISTS idx_users_school_role_name
    ON public.users(school_id, role, full_name);

  -- niveaux, sections, niveau_sections, exam_types, academic_years, semesters
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'niveaux') THEN
    CREATE INDEX IF NOT EXISTS idx_niveaux_active_order ON public.niveaux(is_active, display_order);
  END IF;
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'sections') THEN
    CREATE INDEX IF NOT EXISTS idx_sections_active_order ON public.sections(is_active, display_order);
  END IF;
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'niveau_sections') THEN
    CREATE INDEX IF NOT EXISTS idx_niveau_sections_niveau_section ON public.niveau_sections(niveau_id, section_id);
  END IF;
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'exam_types') THEN
    CREATE INDEX IF NOT EXISTS idx_exam_types_school_active_name ON public.exam_types(school_id, is_active, name);
  END IF;
  CREATE INDEX IF NOT EXISTS idx_academic_years_school_current ON public.academic_years(school_id, is_current);
  CREATE INDEX IF NOT EXISTS idx_semesters_school_number ON public.semesters(school_id, number);

  -- subjects & curriculum
  CREATE INDEX IF NOT EXISTS idx_subjects_school_active_name ON public.subjects(school_id, is_active, name);
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'curriculum') THEN
    CREATE INDEX IF NOT EXISTS idx_curriculum_school_active ON public.curriculum(school_id, is_active, coefficient DESC);
    CREATE INDEX IF NOT EXISTS idx_curriculum_subject_id ON public.curriculum(subject_id);
    CREATE INDEX IF NOT EXISTS idx_curriculum_niveau_id ON public.curriculum(niveau_id);
    CREATE INDEX IF NOT EXISTS idx_curriculum_section_id ON public.curriculum(section_id);
  END IF;

  -- subject_offerings & teacher_assignments & timetable_slots
  CREATE INDEX IF NOT EXISTS idx_subject_offerings_school_class ON public.subject_offerings(school_id, class_id);
  CREATE INDEX IF NOT EXISTS idx_subject_offerings_class_semester ON public.subject_offerings(class_id, semester_id);
  CREATE INDEX IF NOT EXISTS idx_subject_offerings_teacher ON public.subject_offerings(teacher_id);
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'teacher_assignments') THEN
    CREATE INDEX IF NOT EXISTS idx_teacher_assignments_school_active_class
      ON public.teacher_assignments(school_id, is_active, class_id, teacher_id);
  END IF;
  CREATE INDEX IF NOT EXISTS idx_timetable_slots_offering_day
    ON public.timetable_slots(subject_offering_id, day_of_week, start_time);
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'timetable_slots' AND column_name = 'school_id') THEN
    CREATE INDEX IF NOT EXISTS idx_timetable_slots_school_id ON public.timetable_slots(school_id);
  END IF;

  -- announcements, suggestions, documents, payments
  CREATE INDEX IF NOT EXISTS idx_announcements_global_school_pub
    ON public.announcements_global(school_id, is_pinned DESC, published_at DESC);
  CREATE INDEX IF NOT EXISTS idx_announcements_class_school_pub
    ON public.announcements_class(school_id, published_at DESC);
  CREATE INDEX IF NOT EXISTS idx_announcements_class_class_pub
    ON public.announcements_class(class_id, published_at DESC);
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'announcement_attachments') THEN
    CREATE INDEX IF NOT EXISTS idx_announcement_attachments_ann_created
      ON public.announcement_attachments(announcement_id, created_at);
  END IF;
  CREATE INDEX IF NOT EXISTS idx_documents_school_created
    ON public.documents(school_id, created_at DESC);
  CREATE INDEX IF NOT EXISTS idx_suggestions_school_created
    ON public.suggestions(school_id, created_at DESC);
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'suggestion_attachments') THEN
    CREATE INDEX IF NOT EXISTS idx_suggestion_attachments_sugg ON public.suggestion_attachments(suggestion_id);
  END IF;
  CREATE INDEX IF NOT EXISTS idx_suggestion_replies_sugg_created
    ON public.suggestion_replies(suggestion_id, created_at);
  CREATE INDEX IF NOT EXISTS idx_payments_school_due ON public.payments(school_id, due_date DESC);
  CREATE INDEX IF NOT EXISTS idx_payments_plan_id ON public.payments(payment_plan_id);
  CREATE INDEX IF NOT EXISTS idx_payment_plans_school_enrollment ON public.payment_plans(school_id, enrollment_id);
END $$;

-- 2. Wrap RLS helper functions in InitPlans `(SELECT ...)` across all tenant tables

-- USERS
DROP POLICY IF EXISTS "users_select_tenant_isolation" ON public.users;
CREATE POLICY "users_select_tenant_isolation" ON public.users
  FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR (SELECT public.is_super_admin())
    OR (school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
  );

DROP POLICY IF EXISTS "users_insert_tenant_isolation" ON public.users;
CREATE POLICY "users_insert_tenant_isolation" ON public.users
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
  );

DROP POLICY IF EXISTS "users_update_tenant_isolation" ON public.users;
CREATE POLICY "users_update_tenant_isolation" ON public.users
  FOR UPDATE TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR (SELECT public.is_super_admin())
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
  )
  WITH CHECK (
    id = (SELECT auth.uid())
    OR (SELECT public.is_super_admin())
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
  );

DROP POLICY IF EXISTS "users_delete_tenant_isolation" ON public.users;
CREATE POLICY "users_delete_tenant_isolation" ON public.users
  FOR DELETE TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
  );

-- SCHOOLS & SCHOOL_SUBSCRIPTIONS
DROP POLICY IF EXISTS "schools_select_tenant_isolation" ON public.schools;
DROP POLICY IF EXISTS "Schools viewable by authenticated users" ON public.schools;
CREATE POLICY "Schools viewable by authenticated users" ON public.schools
  FOR SELECT TO authenticated
  USING (
    id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "schools_manage_super_admin_only" ON public.schools;
CREATE POLICY "schools_manage_super_admin_only" ON public.schools
  FOR ALL TO authenticated
  USING ((SELECT public.is_super_admin()))
  WITH CHECK ((SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "Subscriptions viewable by authenticated users" ON public.school_subscriptions;
CREATE POLICY "Subscriptions viewable by authenticated users" ON public.school_subscriptions
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

-- ACADEMIC_YEARS & SEMESTERS
DROP POLICY IF EXISTS "academic_years_select_tenant" ON public.academic_years;
CREATE POLICY "academic_years_select_tenant" ON public.academic_years
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "academic_years_manage_tenant" ON public.academic_years;
CREATE POLICY "academic_years_manage_tenant" ON public.academic_years
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "semesters_select_tenant" ON public.semesters;
CREATE POLICY "semesters_select_tenant" ON public.semesters
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "semesters_manage_tenant" ON public.semesters;
CREATE POLICY "semesters_manage_tenant" ON public.semesters
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- CLASSES & GROUPS
DROP POLICY IF EXISTS "classes_select_tenant" ON public.classes;
CREATE POLICY "classes_select_tenant" ON public.classes
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "classes_manage_tenant" ON public.classes;
CREATE POLICY "classes_manage_tenant" ON public.classes
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "groups_select_tenant" ON public.groups;
CREATE POLICY "groups_select_tenant" ON public.groups
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "groups_manage_tenant" ON public.groups;
CREATE POLICY "groups_manage_tenant" ON public.groups
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- ENROLLMENTS
DROP POLICY IF EXISTS "enrollments_select_tenant" ON public.enrollments;
CREATE POLICY "enrollments_select_tenant" ON public.enrollments
  FOR SELECT TO authenticated
  USING (
    (user_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "enrollments_manage_tenant" ON public.enrollments;
CREATE POLICY "enrollments_manage_tenant" ON public.enrollments
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- SUBJECTS, SUBJECT_OFFERINGS, GRADE_COMPONENTS
DROP POLICY IF EXISTS "subjects_select_tenant" ON public.subjects;
CREATE POLICY "subjects_select_tenant" ON public.subjects
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "subjects_manage_tenant" ON public.subjects;
CREATE POLICY "subjects_manage_tenant" ON public.subjects
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "subject_offerings_select_tenant" ON public.subject_offerings;
CREATE POLICY "subject_offerings_select_tenant" ON public.subject_offerings
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "subject_offerings_manage_tenant" ON public.subject_offerings;
CREATE POLICY "subject_offerings_manage_tenant" ON public.subject_offerings
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "grade_components_select_tenant" ON public.grade_components;
CREATE POLICY "grade_components_select_tenant" ON public.grade_components
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "grade_components_manage_tenant" ON public.grade_components;
CREATE POLICY "grade_components_manage_tenant" ON public.grade_components
  FOR ALL TO authenticated
  USING (
    (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  )
  WITH CHECK (
    (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

-- ABSENCE_THRESHOLDS
DROP POLICY IF EXISTS "absence_thresholds_select_tenant" ON public.absence_thresholds;
CREATE POLICY "absence_thresholds_select_tenant" ON public.absence_thresholds
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "absence_thresholds_manage_tenant" ON public.absence_thresholds;
CREATE POLICY "absence_thresholds_manage_tenant" ON public.absence_thresholds
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- PAYMENT_PLANS & PAYMENTS
DROP POLICY IF EXISTS "payment_plans_select_tenant" ON public.payment_plans;
CREATE POLICY "payment_plans_select_tenant" ON public.payment_plans
  FOR SELECT TO authenticated
  USING (
    (school_id = (SELECT public.get_user_school_id()) AND (
      (SELECT public.is_school_admin())
      OR enrollment_id IN (SELECT id FROM public.enrollments WHERE user_id = (SELECT auth.uid()))
    ))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "payment_plans_manage_tenant" ON public.payment_plans;
CREATE POLICY "payment_plans_manage_tenant" ON public.payment_plans
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "payments_select_tenant" ON public.payments;
CREATE POLICY "payments_select_tenant" ON public.payments
  FOR SELECT TO authenticated
  USING (
    (school_id = (SELECT public.get_user_school_id()) AND (
      (SELECT public.is_school_admin())
      OR payment_plan_id IN (
        SELECT pp.id FROM public.payment_plans pp
        JOIN public.enrollments e ON pp.enrollment_id = e.id
        WHERE e.user_id = (SELECT auth.uid())
      )
    ))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "payments_manage_tenant" ON public.payments;
CREATE POLICY "payments_manage_tenant" ON public.payments
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- TIMETABLE_SLOTS & DOCUMENTS (including InitPlan-cached restrictive access checks!)
DROP POLICY IF EXISTS "timetable_slots_active_access_restrictive" ON public.timetable_slots;
CREATE POLICY "timetable_slots_active_access_restrictive" ON public.timetable_slots
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT public.is_current_user_access_active()));

DROP POLICY IF EXISTS "timetable_slots_select_tenant" ON public.timetable_slots;
CREATE POLICY "timetable_slots_select_tenant" ON public.timetable_slots
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "timetable_slots_manage_tenant" ON public.timetable_slots;
CREATE POLICY "timetable_slots_manage_tenant" ON public.timetable_slots
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "documents_active_access_restrictive" ON public.documents;
CREATE POLICY "documents_active_access_restrictive" ON public.documents
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT public.is_current_user_access_active()));

DROP POLICY IF EXISTS "documents_select_tenant" ON public.documents;
CREATE POLICY "documents_select_tenant" ON public.documents
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "documents_manage_tenant" ON public.documents;
CREATE POLICY "documents_manage_tenant" ON public.documents
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- ANNOUNCEMENTS & ATTACHMENTS
DROP POLICY IF EXISTS "announcements_global_select_tenant" ON public.announcements_global;
CREATE POLICY "announcements_global_select_tenant" ON public.announcements_global
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "announcements_global_manage_tenant" ON public.announcements_global;
CREATE POLICY "announcements_global_manage_tenant" ON public.announcements_global
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "announcements_class_select_tenant" ON public.announcements_class;
CREATE POLICY "announcements_class_select_tenant" ON public.announcements_class
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "announcements_class_manage_tenant" ON public.announcements_class;
CREATE POLICY "announcements_class_manage_tenant" ON public.announcements_class
  FOR ALL TO authenticated
  USING (
    (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  )
  WITH CHECK (
    (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "Staff manage announcement_attachments" ON public.announcement_attachments;
CREATE POLICY "Staff manage announcement_attachments" ON public.announcement_attachments
  FOR ALL TO authenticated
  USING ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
  WITH CHECK ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher');

-- SUGGESTIONS, ATTACHMENTS, REPLIES
DROP POLICY IF EXISTS "suggestions_select_tenant" ON public.suggestions;
CREATE POLICY "suggestions_select_tenant" ON public.suggestions
  FOR SELECT TO authenticated
  USING (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "suggestions_insert_tenant" ON public.suggestions;
CREATE POLICY "suggestions_insert_tenant" ON public.suggestions
  FOR INSERT TO authenticated
  WITH CHECK (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "suggestions_update_tenant" ON public.suggestions;
CREATE POLICY "suggestions_update_tenant" ON public.suggestions
  FOR UPDATE TO authenticated
  USING (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  )
  WITH CHECK (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "suggestions_delete_tenant" ON public.suggestions;
CREATE POLICY "suggestions_delete_tenant" ON public.suggestions
  FOR DELETE TO authenticated
  USING (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "Students can insert suggestion attachments" ON public.suggestion_attachments;
CREATE POLICY "Students can insert suggestion attachments" ON public.suggestion_attachments
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.suggestions s
      WHERE s.id = suggestion_attachments.suggestion_id
        AND s.student_id = (SELECT auth.uid())
    )
    OR (SELECT public.is_school_admin())
  );

DROP POLICY IF EXISTS "suggestion_replies_select_tenant" ON public.suggestion_replies;
CREATE POLICY "suggestion_replies_select_tenant" ON public.suggestion_replies
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "suggestion_replies_manage_tenant" ON public.suggestion_replies;
CREATE POLICY "suggestion_replies_manage_tenant" ON public.suggestion_replies
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- BUILDINGS, FLOORS, ROOMS
DROP POLICY IF EXISTS "buildings_select_tenant" ON public.buildings;
CREATE POLICY "buildings_select_tenant" ON public.buildings
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "buildings_manage_tenant" ON public.buildings;
CREATE POLICY "buildings_manage_tenant" ON public.buildings
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "floors_select_tenant" ON public.floors;
CREATE POLICY "floors_select_tenant" ON public.floors
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "floors_manage_tenant" ON public.floors;
CREATE POLICY "floors_manage_tenant" ON public.floors
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "rooms_select_tenant" ON public.rooms;
CREATE POLICY "rooms_select_tenant" ON public.rooms
  FOR SELECT TO authenticated
  USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "rooms_manage_tenant" ON public.rooms;
CREATE POLICY "rooms_manage_tenant" ON public.rooms
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

-- TEACHER_ASSIGNMENTS (InitPlan-cached multi-tenant policies)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'teacher_assignments') THEN
    DROP POLICY IF EXISTS "Users can view teacher assignments for their school" ON public.teacher_assignments;
    CREATE POLICY "Users can view teacher assignments for their school" ON public.teacher_assignments
      FOR SELECT TO authenticated
      USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()));

    DROP POLICY IF EXISTS "Admins can insert teacher assignments" ON public.teacher_assignments;
    CREATE POLICY "Admins can insert teacher assignments" ON public.teacher_assignments
      FOR INSERT TO authenticated
      WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

    DROP POLICY IF EXISTS "Admins can update teacher assignments" ON public.teacher_assignments;
    CREATE POLICY "Admins can update teacher assignments" ON public.teacher_assignments
      FOR UPDATE TO authenticated
      USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
      WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));

    DROP POLICY IF EXISTS "Admins can delete teacher assignments" ON public.teacher_assignments;
    CREATE POLICY "Admins can delete teacher assignments" ON public.teacher_assignments
      FOR DELETE TO authenticated
      USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()));
  END IF;
END $$;

-- PASSWORD_RESET_REQUESTS (InitPlan-cached policies from 061)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'password_reset_requests') THEN
    DROP POLICY IF EXISTS "password_reset_requests_select_tenant" ON public.password_reset_requests;
    CREATE POLICY "password_reset_requests_select_tenant" ON public.password_reset_requests
      FOR SELECT TO authenticated
      USING (
        (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND (
            school_id = (SELECT public.get_user_school_id())
            OR EXISTS (
              SELECT 1 FROM public.users u
              WHERE (
                u.id = password_reset_requests.user_id
                OR (password_reset_requests.email IS NOT NULL AND LOWER(u.email) = LOWER(password_reset_requests.email))
              )
              AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        )
      );

    DROP POLICY IF EXISTS "password_reset_requests_insert_tenant" ON public.password_reset_requests;
    CREATE POLICY "password_reset_requests_insert_tenant" ON public.password_reset_requests
      FOR INSERT TO authenticated
      WITH CHECK (
        (SELECT public.is_super_admin())
        OR ((SELECT public.is_school_admin()) AND (school_id IS NULL OR school_id = (SELECT public.get_user_school_id())))
      );
  END IF;
END $$;

-- 3. Refresh planner statistics
ANALYZE public.users;
ANALYZE public.classes;
ANALYZE public.enrollments;
ANALYZE public.subjects;
ANALYZE public.subject_offerings;
ANALYZE public.timetable_slots;
ANALYZE public.documents;
ANALYZE public.announcements_global;
ANALYZE public.announcements_class;
ANALYZE public.suggestions;
ANALYZE public.payments;
ANALYZE public.payment_plans;
