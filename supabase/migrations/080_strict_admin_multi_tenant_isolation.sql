-- ==============================================================================
-- Migration 080: Strict Admin Multi-Tenant Isolation, RLS & Trigger Hardening
-- ==============================================================================
-- Hardens database isolation so Admin Dashboard operates strictly under
-- authenticated RLS (without requiring service_role in browser builds):
--   1. Removes unsafe user-editable JWT `user_metadata` role trust from
--      `public.is_school_admin()` and includes `'manager'` alongside
--      `super_admin`, `owner`, `admin`, `staff`.
--   2. Enhances `public.guard_tenant_mutation_integrity()` (with `service_role`
--      & bypass support) and attaches it across all tenant-scoped tables, plus
--      adds a dedicated `timetable_slots` -> `subject_offerings` tenant trigger
--      and a `schools` profile-only update column guard trigger.
--   3. Dynamically purges any stray legacy `PERMISSIVE` policies (e.g., from
--      early pre-051 migrations such as `019`'s `students_read_class_timetable`
--      or `USING (true)` policies) while preserving all `RESTRICTIVE` access
--      policies, and installs unified InitPlan-cached `(SELECT ...)` policies
--      across all tenant, student-private, user-keyed, permission, and config
--      tables (`curriculum`, `exam_types`, `vacation_periods`, `exam_periods`,
--      `payment_pricing`, `timetable_slots`, `user_permissions`,
--      `manager_permissions`, `student_seen_items`, `user_fcm_tokens`, etc.).
--   4. Hardens `documents`, `avatars`, `profiles`, `announcement-attachments`,
--      and `suggestion-attachments` storage bucket policies with tenant checks.
--   5. Sets explicit `search_path = public` on all `SECURITY DEFINER`
--      functions, revokes `anon` execute on admin RPCs, and converts legacy
--      unscoped read/sync RPCs (`sync_subject_offerings_for_class_semester`,
--      `get_payment_pricing_for_enrollment`,
--      `get_current_academic_year_semester_count`, `is_date_vacation`,
--      `is_date_exam_period`, `get_active_exam_period`, `get_class_stats`) to
--      `SECURITY INVOKER` so tenant RLS enforces isolation at the SQL layer.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Harden `is_school_admin()` (never trust user-writable JWT user_metadata)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_school_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    auth.role() = 'service_role'
    OR LOWER(COALESCE(public.get_user_role()::TEXT, '')) IN (
      'super_admin',
      'owner',
      'admin',
      'staff',
      'manager'
    ),
    false
  );
$$;

-- ------------------------------------------------------------------------------
-- 2. Harden tenant mutation integrity & cross-table consistency triggers
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_tenant_mutation_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_school UUID;
  v_req_id TEXT;
BEGIN
  IF auth.role() = 'service_role'
     OR current_setting('app.bypass_privilege_check', true) = 'on'
     OR public.is_super_admin() THEN
    RETURN NEW;
  END IF;

  v_user_school := public.get_user_school_id();
  v_req_id := public.current_request_id();

  IF v_user_school IS NULL THEN
    RAISE EXCEPTION 'P0003: Authenticated user has no assigned tenant school.'
      USING ERRCODE = 'P0003';
  END IF;

  IF NEW.school_id IS NOT NULL AND NEW.school_id IS DISTINCT FROM v_user_school THEN
    INSERT INTO public.security_events (
      user_id, school_id, event_type, severity, request_id, details
    ) VALUES (
      auth.uid(), v_user_school, 'cross_tenant_probing', 'critical', v_req_id,
      jsonb_build_object(
        'table', TG_TABLE_NAME,
        'attempted_school_id', NEW.school_id,
        'actual_user_school_id', v_user_school
      )
    );
    RAISE EXCEPTION 'P0003: Cross-tenant data mutation strictly forbidden.'
      USING ERRCODE = 'P0003';
  END IF;

  IF NEW.school_id IS NULL THEN
    NEW.school_id := v_user_school;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.ensure_timetable_slot_tenant()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offering_school UUID;
BEGIN
  IF NEW.subject_offering_id IS NOT NULL THEN
    SELECT school_id INTO v_offering_school
    FROM public.subject_offerings
    WHERE id = NEW.subject_offering_id;

    IF FOUND AND v_offering_school IS NOT NULL THEN
      IF NEW.school_id IS NOT NULL AND NEW.school_id IS DISTINCT FROM v_offering_school THEN
        RAISE EXCEPTION 'P0003: Timetable slot school_id does not match subject_offering school_id.'
          USING ERRCODE = 'P0003';
      END IF;
      NEW.school_id := v_offering_school;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_school_profile_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_allowed_fields CONSTANT TEXT[] := ARRAY[
    'name',
    'logo_url',
    'bio',
    'phone',
    'email',
    'address',
    'primary_color',
    'secondary_color',
    'updated_at'
  ];
BEGIN
  IF auth.role() = 'service_role'
     OR current_setting('app.bypass_privilege_check', true) = 'on'
     OR public.is_super_admin() THEN
    RETURN NEW;
  END IF;

  IF (to_jsonb(NEW) - v_allowed_fields) IS DISTINCT FROM (to_jsonb(OLD) - v_allowed_fields) THEN
    RAISE EXCEPTION 'P0002: Security violation: Modifying protected school configuration or subscription fields requires platform admin.'
      USING ERRCODE = 'P0002';
  END IF;

  RETURN NEW;
END;
$$;

-- Backfill timetable_slots.school_id from subject_offerings if missing/divergent
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'timetable_slots' AND column_name = 'school_id'
  ) THEN
    UPDATE public.timetable_slots ts
    SET school_id = so.school_id
    FROM public.subject_offerings so
    WHERE ts.subject_offering_id = so.id
      AND ts.school_id IS DISTINCT FROM so.school_id;

    DROP TRIGGER IF EXISTS trg_00_ensure_timetable_slot_tenant ON public.timetable_slots;
    CREATE TRIGGER trg_00_ensure_timetable_slot_tenant
      BEFORE INSERT OR UPDATE ON public.timetable_slots
      FOR EACH ROW
      EXECUTE FUNCTION public.ensure_timetable_slot_tenant();
  END IF;
END $$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'schools'
  ) THEN
    DROP TRIGGER IF EXISTS trg_guard_school_profile_update ON public.schools;
    CREATE TRIGGER trg_guard_school_profile_update
      BEFORE UPDATE ON public.schools
      FOR EACH ROW
      EXECUTE FUNCTION public.guard_school_profile_update();
  END IF;
END $$;

-- Attach tenant integrity trigger across all tables bearing `school_id`
DO $$
DECLARE
  v_tbl TEXT;
  v_tables TEXT[] := ARRAY[
    'academic_years',
    'semesters',
    'classes',
    'groups',
    'enrollments',
    'subjects',
    'subject_offerings',
    'grade_components',
    'grades',
    'curriculum',
    'exam_types',
    'vacation_periods',
    'exam_periods',
    'payment_pricing',
    'payment_plans',
    'payments',
    'absence_records',
    'absence_thresholds',
    'timetable_slots',
    'documents',
    'announcements_global',
    'announcements_class',
    'announcements_student',
    'suggestions',
    'suggestion_replies',
    'buildings',
    'floors',
    'rooms',
    'teacher_assignments',
    'app_settings',
    'school_settings',
    'courses',
    'subject_assignments',
    'subject_exam_config'
  ];
BEGIN
  FOREACH v_tbl IN ARRAY v_tables LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = v_tbl AND column_name = 'school_id'
    ) THEN
      EXECUTE format('DROP TRIGGER IF EXISTS trg_guard_%I_tenant ON public.%I', v_tbl, v_tbl);
      EXECUTE format(
        'CREATE TRIGGER trg_guard_%I_tenant BEFORE INSERT OR UPDATE ON public.%I '
        'FOR EACH ROW EXECUTE FUNCTION public.guard_tenant_mutation_integrity()',
        v_tbl, v_tbl
      );
    END IF;
  END LOOP;
END $$;

-- ------------------------------------------------------------------------------
-- 3. Purge legacy permissive policies and enforce InitPlan-cached tenant RLS
-- ------------------------------------------------------------------------------

-- Group A: Standard tenant tables (same-school read, school-admin write)
DO $$
DECLARE
  v_tbl TEXT;
  v_pol RECORD;
  v_tables TEXT[] := ARRAY[
    'academic_years',
    'semesters',
    'classes',
    'groups',
    'subjects',
    'subject_offerings',
    'curriculum',
    'exam_types',
    'vacation_periods',
    'exam_periods',
    'payment_pricing',
    'absence_thresholds',
    'timetable_slots',
    'documents',
    'announcements_global',
    'buildings',
    'floors',
    'rooms',
    'teacher_assignments',
    'app_settings',
    'school_settings',
    'courses',
    'subject_assignments',
    'subject_exam_config'
  ];
BEGIN
  FOREACH v_tbl IN ARRAY v_tables LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = v_tbl AND column_name = 'school_id'
    ) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_tbl);
      EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', v_tbl);

      FOR v_pol IN
        SELECT policyname
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = v_tbl
          AND permissive = 'PERMISSIVE'
      LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_pol.policyname, v_tbl);
      END LOOP;

      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated '
        'USING ((school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()))',
        v_tbl || '_select_tenant', v_tbl
      );
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated '
        'WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()))',
        v_tbl || '_insert_tenant', v_tbl
      );
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated '
        'USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin())) '
        'WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()))',
        v_tbl || '_update_tenant', v_tbl
      );
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated '
        'USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))',
        v_tbl || '_delete_tenant', v_tbl
      );
    END IF;
  END LOOP;
END $$;

-- Group B: Teacher-and-admin writable tenant tables (grade_components, announcements_class, announcements_student)
DO $$
DECLARE
  v_tbl TEXT;
  v_pol RECORD;
  v_tables TEXT[] := ARRAY['grade_components', 'announcements_class'];
BEGIN
  FOREACH v_tbl IN ARRAY v_tables LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = v_tbl AND column_name = 'school_id'
    ) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_tbl);
      EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', v_tbl);

      FOR v_pol IN
        SELECT policyname FROM pg_policies
        WHERE schemaname = 'public' AND tablename = v_tbl AND permissive = 'PERMISSIVE'
      LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_pol.policyname, v_tbl);
      END LOOP;

      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated '
        'USING ((school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()))',
        v_tbl || '_select_tenant', v_tbl
      );
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR ALL TO authenticated '
        'USING ((((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = ''teacher'') AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin())) '
        'WITH CHECK ((((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = ''teacher'') AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()))',
        v_tbl || '_manage_tenant', v_tbl
      );
    END IF;
  END LOOP;
END $$;

DO $$
DECLARE
  v_pol RECORD;
  v_has_student_col BOOLEAN;
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'announcements_student' AND column_name = 'school_id'
  ) THEN
    SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'announcements_student' AND column_name = 'student_id'
    ) INTO v_has_student_col;

    ALTER TABLE public.announcements_student ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT, UPDATE, DELETE ON public.announcements_student TO authenticated;

    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'announcements_student' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.announcements_student', v_pol.policyname);
    END LOOP;

    IF v_has_student_col THEN
      CREATE POLICY "announcements_student_select_tenant" ON public.announcements_student
        FOR SELECT TO authenticated
        USING (
          (SELECT public.is_super_admin())
          OR (
            school_id = (SELECT public.get_user_school_id())
            AND school_id IS NOT NULL
            AND (
              student_id = (SELECT auth.uid())
              OR (SELECT public.is_school_admin())
              OR (SELECT public.get_user_role()) = 'teacher'
            )
          )
        );
    ELSE
      CREATE POLICY "announcements_student_select_tenant" ON public.announcements_student
        FOR SELECT TO authenticated
        USING (
          (school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
          OR (SELECT public.is_super_admin())
        );
    END IF;

    CREATE POLICY "announcements_student_manage_tenant" ON public.announcements_student
      FOR ALL TO authenticated
      USING (
        (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()))
        OR (SELECT public.is_super_admin())
      )
      WITH CHECK (
        (((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher') AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
        OR (SELECT public.is_super_admin())
      );
  END IF;
END $$;

-- Group C: Student-private tenant tables (drop stray permissive policies, preserve student isolation)
DO $$
DECLARE
  v_tbl TEXT;
  v_pol RECORD;
  v_private_tables TEXT[] := ARRAY[
    'enrollments',
    'absence_records',
    'grades',
    'payment_plans',
    'payments',
    'suggestions',
    'suggestion_replies',
    'announcement_attachments',
    'suggestion_attachments'
  ];
BEGIN
  FOREACH v_tbl IN ARRAY v_private_tables LOOP
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = v_tbl) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_tbl);
      FOR v_pol IN
        SELECT policyname FROM pg_policies
        WHERE schemaname = 'public' AND tablename = v_tbl AND permissive = 'PERMISSIVE'
      LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_pol.policyname, v_tbl);
      END LOOP;
    END IF;
  END LOOP;
END $$;

-- enrollments
CREATE POLICY "enrollments_select_tenant" ON public.enrollments
  FOR SELECT TO authenticated
  USING (
    (user_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager') AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

CREATE POLICY "enrollments_manage_tenant" ON public.enrollments
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()));

-- absence_records
CREATE POLICY "absences_select_tenant" ON public.absence_records
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND (
        (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
        OR student_id = (SELECT auth.uid())
        OR enrollment_id IN (
          SELECT e.id FROM public.enrollments e
          WHERE e.user_id = (SELECT auth.uid())
            AND e.school_id = (SELECT public.get_user_school_id())
        )
      )
    )
  );

CREATE POLICY "absences_manage_tenant" ON public.absence_records
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
    )
  );

-- grades
CREATE POLICY "grades_select_tenant" ON public.grades
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND (
        (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
        OR student_id = (SELECT auth.uid())
        OR enrollment_id IN (
          SELECT e.id FROM public.enrollments e
          WHERE e.user_id = (SELECT auth.uid())
            AND e.school_id = (SELECT public.get_user_school_id())
        )
      )
    )
  );

CREATE POLICY "grades_manage_tenant" ON public.grades
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
    )
  );

-- payment_plans
CREATE POLICY "payment_plans_select_tenant" ON public.payment_plans
  FOR SELECT TO authenticated
  USING (
    (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND (
        (SELECT public.is_school_admin())
        OR enrollment_id IN (
          SELECT id FROM public.enrollments
          WHERE user_id = (SELECT auth.uid())
            AND school_id = (SELECT public.get_user_school_id())
        )
      )
    )
    OR (SELECT public.is_super_admin())
  );

CREATE POLICY "payment_plans_manage_tenant" ON public.payment_plans
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()));

-- payments
CREATE POLICY "payments_select_tenant" ON public.payments
  FOR SELECT TO authenticated
  USING (
    (
      school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
      AND (
        (SELECT public.is_school_admin())
        OR student_id = (SELECT auth.uid())
        OR payment_plan_id IN (
          SELECT pp.id FROM public.payment_plans pp
          JOIN public.enrollments e ON pp.enrollment_id = e.id
          WHERE e.user_id = (SELECT auth.uid())
            AND pp.school_id = (SELECT public.get_user_school_id())
        )
      )
    )
    OR (SELECT public.is_super_admin())
  );

CREATE POLICY "payments_manage_tenant" ON public.payments
  FOR ALL TO authenticated
  USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))
  WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL) OR (SELECT public.is_super_admin()));

-- suggestions
CREATE POLICY "suggestions_select_tenant" ON public.suggestions
  FOR SELECT TO authenticated
  USING (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

CREATE POLICY "suggestions_insert_tenant" ON public.suggestions
  FOR INSERT TO authenticated
  WITH CHECK (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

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

CREATE POLICY "suggestions_delete_tenant" ON public.suggestions
  FOR DELETE TO authenticated
  USING (
    (student_id = (SELECT auth.uid()) AND school_id = (SELECT public.get_user_school_id()))
    OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );

-- suggestion_attachments
CREATE POLICY "suggestion_attachments_select_tenant" ON public.suggestion_attachments
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR EXISTS (
      SELECT 1 FROM public.suggestions s
      WHERE s.id = suggestion_attachments.suggestion_id
        AND s.school_id = (SELECT public.get_user_school_id())
        AND (
          s.student_id = (SELECT auth.uid())
          OR (SELECT public.is_school_admin())
        )
    )
  );

CREATE POLICY "suggestion_attachments_insert_tenant" ON public.suggestion_attachments
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR EXISTS (
      SELECT 1 FROM public.suggestions s
      WHERE s.id = suggestion_attachments.suggestion_id
        AND s.school_id = (SELECT public.get_user_school_id())
        AND (
          s.student_id = (SELECT auth.uid())
          OR (SELECT public.is_school_admin())
        )
    )
  );

CREATE POLICY "suggestion_attachments_manage_tenant" ON public.suggestion_attachments
  FOR DELETE TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR EXISTS (
      SELECT 1 FROM public.suggestions s
      WHERE s.id = suggestion_attachments.suggestion_id
        AND s.school_id = (SELECT public.get_user_school_id())
        AND (
          s.student_id = (SELECT auth.uid())
          OR (SELECT public.is_school_admin())
        )
    )
  );

-- suggestion_replies
CREATE POLICY "suggestion_replies_select_tenant" ON public.suggestion_replies
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR EXISTS (
      SELECT 1 FROM public.suggestions s
      WHERE s.id = suggestion_replies.suggestion_id
        AND s.school_id = (SELECT public.get_user_school_id())
        AND (
          s.student_id = (SELECT auth.uid())
          OR (SELECT public.is_school_admin())
        )
    )
  );

CREATE POLICY "suggestion_replies_manage_tenant" ON public.suggestion_replies
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id = (SELECT public.get_user_school_id())
      AND EXISTS (
        SELECT 1 FROM public.suggestions s
        WHERE s.id = suggestion_replies.suggestion_id
          AND s.school_id = (SELECT public.get_user_school_id())
      )
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id = (SELECT public.get_user_school_id())
      AND EXISTS (
        SELECT 1 FROM public.suggestions s
        WHERE s.id = suggestion_replies.suggestion_id
          AND s.school_id = (SELECT public.get_user_school_id())
      )
    )
  );

-- announcement_attachments
CREATE POLICY "announcement_attachments_select_tenant" ON public.announcement_attachments
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      scope = 'global'
      AND EXISTS (
        SELECT 1 FROM public.announcements_global ag
        WHERE ag.id = announcement_attachments.announcement_id
          AND ag.school_id = (SELECT public.get_user_school_id())
      )
    )
    OR (
      scope IN ('class', 'student')
      AND EXISTS (
        SELECT 1 FROM public.announcements_class ac
        WHERE ac.id = announcement_attachments.announcement_id
          AND ac.school_id = (SELECT public.get_user_school_id())
      )
    )
  );

CREATE POLICY "announcement_attachments_manage_tenant" ON public.announcement_attachments
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
      AND (
        (
          scope = 'global'
          AND EXISTS (
            SELECT 1 FROM public.announcements_global ag
            WHERE ag.id = announcement_attachments.announcement_id
              AND ag.school_id = (SELECT public.get_user_school_id())
          )
        )
        OR (
          scope IN ('class', 'student')
          AND EXISTS (
            SELECT 1 FROM public.announcements_class ac
            WHERE ac.id = announcement_attachments.announcement_id
              AND ac.school_id = (SELECT public.get_user_school_id())
          )
        )
      )
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      ((SELECT public.is_school_admin()) OR (SELECT public.get_user_role()) = 'teacher')
      AND (
        (
          scope = 'global'
          AND EXISTS (
            SELECT 1 FROM public.announcements_global ag
            WHERE ag.id = announcement_attachments.announcement_id
              AND ag.school_id = (SELECT public.get_user_school_id())
          )
        )
        OR (
          scope IN ('class', 'student')
          AND EXISTS (
            SELECT 1 FROM public.announcements_class ac
            WHERE ac.id = announcement_attachments.announcement_id
              AND ac.school_id = (SELECT public.get_user_school_id())
          )
        )
      )
    )
  );

-- Group D: User-keyed tables without `school_id` (student_seen_items, user_fcm_tokens, user_permissions, manager_permissions, course_views)
DO $$
DECLARE
  v_pol RECORD;
BEGIN
  -- student_seen_items
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'student_seen_items') THEN
    ALTER TABLE public.student_seen_items ENABLE ROW LEVEL SECURITY;
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'student_seen_items' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.student_seen_items', v_pol.policyname);
    END LOOP;

    CREATE POLICY "student_seen_items_tenant" ON public.student_seen_items
      FOR ALL TO authenticated
      USING (
        student_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = student_seen_items.student_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      )
      WITH CHECK (
        student_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = student_seen_items.student_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      );
  END IF;

  -- user_fcm_tokens
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'user_fcm_tokens') THEN
    ALTER TABLE public.user_fcm_tokens ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_fcm_tokens TO authenticated;
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'user_fcm_tokens' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.user_fcm_tokens', v_pol.policyname);
    END LOOP;

    CREATE POLICY "user_fcm_tokens_owner_manage" ON public.user_fcm_tokens
      FOR ALL TO authenticated
      USING (user_id = (SELECT auth.uid()) OR (SELECT public.is_super_admin()))
      WITH CHECK (user_id = (SELECT auth.uid()) OR (SELECT public.is_super_admin()));

    CREATE POLICY "user_fcm_tokens_admin_read_delete" ON public.user_fcm_tokens
      FOR SELECT TO authenticated
      USING (
        (SELECT public.is_school_admin())
        AND EXISTS (
          SELECT 1 FROM public.users u
          WHERE u.id = user_fcm_tokens.user_id
            AND u.school_id = (SELECT public.get_user_school_id())
        )
      );
  END IF;

  -- user_permissions
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'user_permissions') THEN
    ALTER TABLE public.user_permissions ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_permissions TO authenticated;
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'user_permissions' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.user_permissions', v_pol.policyname);
    END LOOP;

    CREATE POLICY "user_permissions_select_tenant" ON public.user_permissions
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = user_permissions.user_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      );

    CREATE POLICY "user_permissions_manage_tenant" ON public.user_permissions
      FOR ALL TO authenticated
      USING (
        (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = user_permissions.user_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      )
      WITH CHECK (
        (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = user_permissions.user_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      );
  END IF;

  -- manager_permissions (handle either manager_id or user_id column)
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'manager_permissions') THEN
    ALTER TABLE public.manager_permissions ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT, UPDATE, DELETE ON public.manager_permissions TO authenticated;
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'manager_permissions' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.manager_permissions', v_pol.policyname);
    END LOOP;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'manager_permissions' AND column_name = 'manager_id'
    ) THEN
      CREATE POLICY "manager_permissions_select_tenant" ON public.manager_permissions
        FOR SELECT TO authenticated
        USING (
          manager_id = (SELECT auth.uid())
          OR (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.manager_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        );
      CREATE POLICY "manager_permissions_manage_tenant" ON public.manager_permissions
        FOR ALL TO authenticated
        USING (
          (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.manager_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        )
        WITH CHECK (
          (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.manager_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        );
    ELSIF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'manager_permissions' AND column_name = 'user_id'
    ) THEN
      CREATE POLICY "manager_permissions_select_tenant" ON public.manager_permissions
        FOR SELECT TO authenticated
        USING (
          user_id = (SELECT auth.uid())
          OR (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.user_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        );
      CREATE POLICY "manager_permissions_manage_tenant" ON public.manager_permissions
        FOR ALL TO authenticated
        USING (
          (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.user_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        )
        WITH CHECK (
          (SELECT public.is_super_admin())
          OR (
            (SELECT public.is_school_admin())
            AND EXISTS (
              SELECT 1 FROM public.users u
              WHERE u.id = manager_permissions.user_id
                AND u.school_id = (SELECT public.get_user_school_id())
            )
          )
        );
    END IF;
  END IF;

  -- course_views
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'course_views' AND column_name = 'student_id'
  ) THEN
    ALTER TABLE public.course_views ENABLE ROW LEVEL SECURITY;
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'course_views' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.course_views', v_pol.policyname);
    END LOOP;

    CREATE POLICY "course_views_tenant" ON public.course_views
      FOR ALL TO authenticated
      USING (
        student_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
        OR (
          (SELECT public.is_school_admin())
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE u.id = course_views.student_id
              AND u.school_id = (SELECT public.get_user_school_id())
          )
        )
      )
      WITH CHECK (
        student_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
      );
  END IF;
END $$;

-- Group E: Core identity & school profile tables (`users`, `schools`, `school_subscriptions`)
DO $$
DECLARE
  v_pol RECORD;
BEGIN
  FOR v_pol IN
    SELECT policyname FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'users' AND permissive = 'PERMISSIVE'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.users', v_pol.policyname);
  END LOOP;

  CREATE POLICY "users_select_tenant_isolation" ON public.users
    FOR SELECT TO authenticated
    USING (
      id = (SELECT auth.uid())
      OR (SELECT public.is_super_admin())
      OR (school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
    );

  CREATE POLICY "users_insert_tenant_isolation" ON public.users
    FOR INSERT TO authenticated
    WITH CHECK (
      (SELECT public.is_super_admin())
      OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
    );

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
      OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()) AND school_id IS NOT NULL)
    );

  CREATE POLICY "users_delete_tenant_isolation" ON public.users
    FOR DELETE TO authenticated
    USING (
      (SELECT public.is_super_admin())
      OR ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    );

  -- schools
  FOR v_pol IN
    SELECT policyname FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'schools' AND permissive = 'PERMISSIVE'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.schools', v_pol.policyname);
  END LOOP;

  CREATE POLICY "schools_select_tenant_isolation" ON public.schools
    FOR SELECT TO authenticated
    USING (
      id = (SELECT public.get_user_school_id())
      OR (SELECT public.is_super_admin())
    );

  CREATE POLICY "schools_update_own_profile" ON public.schools
    FOR UPDATE TO authenticated
    USING (
      ((SELECT public.is_school_admin()) AND id = (SELECT public.get_user_school_id()))
      OR (SELECT public.is_super_admin())
    )
    WITH CHECK (
      ((SELECT public.is_school_admin()) AND id = (SELECT public.get_user_school_id()))
      OR (SELECT public.is_super_admin())
    );

  CREATE POLICY "schools_insert_super_admin_only" ON public.schools
    FOR INSERT TO authenticated
    WITH CHECK ((SELECT public.is_super_admin()));

  CREATE POLICY "schools_delete_super_admin_only" ON public.schools
    FOR DELETE TO authenticated
    USING ((SELECT public.is_super_admin()));

  -- school_subscriptions
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'school_subscriptions') THEN
    FOR v_pol IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'school_subscriptions' AND permissive = 'PERMISSIVE'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.school_subscriptions', v_pol.policyname);
    END LOOP;

    CREATE POLICY "school_subscriptions_select_tenant" ON public.school_subscriptions
      FOR SELECT TO authenticated
      USING (
        school_id = (SELECT public.get_user_school_id())
        OR (SELECT public.is_super_admin())
      );

    CREATE POLICY "school_subscriptions_manage_super_admin_only" ON public.school_subscriptions
      FOR ALL TO authenticated
      USING ((SELECT public.is_super_admin()))
      WITH CHECK ((SELECT public.is_super_admin()));
  END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 4. Shared catalog tables (`niveaux`, `sections`, `niveau_sections`)
--    NOTE: Per-school grade level visibility is stored in `app_settings`
--    (`school_niveaux_scope` via `SchoolNiveauxScope`), while `niveaux` /
--    `sections` / `niveau_sections` act as shared Tunisian curriculum catalogs.
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  v_tbl TEXT;
  v_pol RECORD;
BEGIN
  FOREACH v_tbl IN ARRAY ARRAY['niveaux', 'sections', 'niveau_sections'] LOOP
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = v_tbl) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_tbl);
      FOR v_pol IN
        SELECT policyname FROM pg_policies
        WHERE schemaname = 'public' AND tablename = v_tbl AND permissive = 'PERMISSIVE'
      LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', v_pol.policyname, v_tbl);
      END LOOP;

      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (true)',
        v_tbl || '_select_authenticated', v_tbl
      );
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR ALL TO authenticated '
        'USING ((SELECT public.is_super_admin()) OR (SELECT public.is_school_admin())) '
        'WITH CHECK ((SELECT public.is_super_admin()) OR (SELECT public.is_school_admin()))',
        v_tbl || '_admin_manage', v_tbl
      );
    END IF;
  END LOOP;
END $$;

-- ------------------------------------------------------------------------------
-- 5. Storage Buckets Multi-Tenant Policies (`documents`, `avatars`, `profiles`,
--    `announcement-attachments`, `suggestion-attachments`, `suggestions`)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Tenant authenticated read access for documents bucket" ON storage.objects;
CREATE POLICY "Tenant authenticated read access for documents bucket"
ON storage.objects FOR SELECT
TO authenticated
USING (
  bucket_id = 'documents'
  AND public.is_current_user_access_active()
  AND (
    public.is_super_admin()
    OR (
      CASE
        WHEN (storage.foldername(name))[1] = 'bug_reports'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        ELSE TRUE
      END
    )
  )
);

DROP POLICY IF EXISTS "Tenant admin write access for documents bucket" ON storage.objects;
CREATE POLICY "Tenant admin write access for documents bucket"
ON storage.objects FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'documents'
  AND (
    public.is_super_admin()
    OR (
      (public.is_school_admin() OR public.get_user_role() = 'teacher')
      AND (
        (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        OR (
          (storage.foldername(name))[1] = 'bug_reports'
          AND (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        )
      )
    )
  )
);

DROP POLICY IF EXISTS "Tenant admin delete access for documents bucket" ON storage.objects;
CREATE POLICY "Tenant admin delete access for documents bucket"
ON storage.objects FOR DELETE
TO authenticated
USING (
  bucket_id = 'documents'
  AND (
    public.is_super_admin()
    OR (
      (public.is_school_admin() OR public.get_user_role() = 'teacher')
      AND (
        (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        OR (
          (storage.foldername(name))[1] = 'bug_reports'
          AND (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        )
      )
    )
  )
);

DROP POLICY IF EXISTS "Tenant admin update access for documents bucket" ON storage.objects;
CREATE POLICY "Tenant admin update access for documents bucket"
ON storage.objects FOR UPDATE
TO authenticated
USING (
  bucket_id = 'documents'
  AND (
    public.is_super_admin()
    OR (
      (public.is_school_admin() OR public.get_user_role() = 'teacher')
      AND (
        (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        OR (
          (storage.foldername(name))[1] = 'bug_reports'
          AND (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        )
      )
    )
  )
)
WITH CHECK (
  bucket_id = 'documents'
  AND (
    public.is_super_admin()
    OR (
      (public.is_school_admin() OR public.get_user_role() = 'teacher')
      AND (
        (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        OR (
          (storage.foldername(name))[1] = 'bug_reports'
          AND (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        )
      )
    )
  )
);

DROP POLICY IF EXISTS "Tenant authenticated read media buckets" ON storage.objects;
CREATE POLICY "Tenant authenticated read media buckets"
ON storage.objects FOR SELECT
TO authenticated
USING (
  bucket_id IN ('avatars', 'profiles', 'announcement-attachments', 'suggestion-attachments', 'suggestions')
  AND public.is_current_user_access_active()
  AND (
    public.is_super_admin()
    OR (
      CASE
        WHEN COALESCE((storage.foldername(name))[1], '') = 'avatars'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'logos'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'bug_reports'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        ELSE TRUE
      END
    )
  )
);

DROP POLICY IF EXISTS "Tenant staff manage media buckets" ON storage.objects;
CREATE POLICY "Tenant staff manage media buckets"
ON storage.objects FOR ALL
TO authenticated
USING (
  bucket_id IN ('avatars', 'profiles', 'announcement-attachments', 'suggestion-attachments', 'suggestions')
  AND (
    public.is_super_admin()
    OR public.is_school_admin()
    OR public.get_user_role() = 'teacher'
    OR (
      bucket_id IN ('suggestion-attachments', 'suggestions')
      AND public.is_current_user_access_active()
    )
  )
  AND (
    public.is_super_admin()
    OR (
      CASE
        WHEN COALESCE((storage.foldername(name))[1], '') = 'avatars'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'logos'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'bug_reports'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        ELSE TRUE
      END
    )
  )
)
WITH CHECK (
  bucket_id IN ('avatars', 'profiles', 'announcement-attachments', 'suggestion-attachments', 'suggestions')
  AND (
    public.is_super_admin()
    OR public.is_school_admin()
    OR public.get_user_role() = 'teacher'
    OR (
      bucket_id IN ('suggestion-attachments', 'suggestions')
      AND public.is_current_user_access_active()
    )
  )
  AND (
    public.is_super_admin()
    OR (
      CASE
        WHEN COALESCE((storage.foldername(name))[1], '') = 'avatars'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'logos'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') = 'bug_reports'
             AND COALESCE((storage.foldername(name))[2], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[2] = public.get_user_school_id()::TEXT
        WHEN COALESCE((storage.foldername(name))[1], '') ~ '^[0-9a-fA-F-]{36}$'
          THEN (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
        ELSE TRUE
      END
    )
  )
);

-- ------------------------------------------------------------------------------
-- 6. Function search_path, EXECUTE privileges & legacy RPC INVOKER hardening
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  r RECORD;
BEGIN
  -- Ensure all SECURITY DEFINER functions in `public` pin search_path = public
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef = true
      AND (
        p.proconfig IS NULL
        OR NOT EXISTS (
          SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg LIKE 'search_path=%'
        )
      )
  LOOP
    EXECUTE format('ALTER FUNCTION %s SET search_path = public', r.sig);
  END LOOP;

  -- Switch legacy pre-051 academic/pricing/stats RPCs to SECURITY INVOKER so
  -- strict tenant RLS above governs every row without breaking return types
  FOR r IN
    SELECT p.oid::regprocedure AS sig, p.proname
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'sync_subject_offerings_for_class_semester',
        'get_payment_pricing_for_enrollment',
        'get_current_academic_year_semester_count',
        'is_date_vacation',
        'is_date_exam_period',
        'get_active_exam_period',
        'get_class_stats'
      )
  LOOP
    EXECUTE format('ALTER FUNCTION %s SECURITY INVOKER SET search_path = public', r.sig);
  END LOOP;

  -- Revoke anon/PUBLIC execute from privileged admin/session RPCs
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'toggle_user_active_status',
        'sync_subject_offerings_for_class_semester',
        'get_class_stats',
        'admin_process_password_reset_requests',
        'kill_session_or_lock_account',
        'super_admin_reset_password',
        'super_admin_set_school_status',
        'create_school_backup_snapshot',
        'restore_school_backup_snapshot'
      )
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', r.sig);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', r.sig);
  END LOOP;
  -- Enforce security_invoker on views such as vw_announcements
  IF EXISTS (
    SELECT 1 FROM pg_views
    WHERE schemaname = 'public'
      AND viewname = 'vw_announcements'
  ) THEN
    EXECUTE 'ALTER VIEW public.vw_announcements SET (security_invoker = true)';
  END IF;
END $$;
