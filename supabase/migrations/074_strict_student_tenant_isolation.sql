-- ==============================================================================
-- Migration 074: Strict Student Multi-Tenant RLS & SECURITY DEFINER RPC Isolation
-- ==============================================================================
-- Fixes remaining database-level cross-school / cross-student exposure paths:
--   1. Drops legacy permissive `USING (true)` / `auth.uid() IS NOT NULL` RLS
--      policies from migrations 006/007/008/019/047/20250113 on semesters,
--      subjects, subject_offerings, absence_thresholds, announcement_attachments,
--      suggestion_attachments, suggestion_replies, and app_settings (if present).
--   2. Replaces attachment/reply policies with strict school_id & owner checks.
--   3. Hardens SECURITY DEFINER student & curriculum RPCs with explicit caller
--      identity verification (`auth.uid()` / `public.get_user_school_id()`),
--      explicit school_id join predicates, and `SET search_path = public`.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Drop legacy permissive policies that OR-bypass tenant isolation
-- ------------------------------------------------------------------------------

-- semesters
DROP POLICY IF EXISTS "authenticated_read_semesters" ON public.semesters;
DROP POLICY IF EXISTS "Users can view semesters" ON public.semesters;
DROP POLICY IF EXISTS "users_semesters_select" ON public.semesters;
DROP POLICY IF EXISTS "all_see_semesters" ON public.semesters;
DROP POLICY IF EXISTS "all_users_view_semesters" ON public.semesters;
DROP POLICY IF EXISTS "semesters_select_tenant" ON public.semesters;
CREATE POLICY "semesters_select_tenant" ON public.semesters
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

-- subjects
DROP POLICY IF EXISTS "authenticated_read_subjects" ON public.subjects;
DROP POLICY IF EXISTS "Users can view subjects" ON public.subjects;
DROP POLICY IF EXISTS "users_subjects_select" ON public.subjects;
DROP POLICY IF EXISTS "all_see_subjects" ON public.subjects;
DROP POLICY IF EXISTS "students_view_subjects" ON public.subjects;
DROP POLICY IF EXISTS "subjects_select_tenant" ON public.subjects;
CREATE POLICY "subjects_select_tenant" ON public.subjects
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

-- subject_offerings
DROP POLICY IF EXISTS "authenticated_read_subject_offerings" ON public.subject_offerings;
DROP POLICY IF EXISTS "Users can view subject offerings" ON public.subject_offerings;
DROP POLICY IF EXISTS "users_subject_offerings_select" ON public.subject_offerings;
DROP POLICY IF EXISTS "all_see_subject_offerings" ON public.subject_offerings;
DROP POLICY IF EXISTS "students_view_subject_offerings" ON public.subject_offerings;
DROP POLICY IF EXISTS "subject_offerings_select_tenant" ON public.subject_offerings;
CREATE POLICY "subject_offerings_select_tenant" ON public.subject_offerings
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

-- absence_thresholds
DROP POLICY IF EXISTS "all_see_absence_thresholds" ON public.absence_thresholds;
DROP POLICY IF EXISTS "all_view_absence_thresholds" ON public.absence_thresholds;
DROP POLICY IF EXISTS "Users can view absence thresholds" ON public.absence_thresholds;
DROP POLICY IF EXISTS "users_absence_thresholds_select" ON public.absence_thresholds;
DROP POLICY IF EXISTS "absence_thresholds_select_tenant" ON public.absence_thresholds;
CREATE POLICY "absence_thresholds_select_tenant" ON public.absence_thresholds
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

-- ------------------------------------------------------------------------------
-- 2. Strict multi-tenant RLS on announcement_attachments
-- ------------------------------------------------------------------------------
ALTER TABLE public.announcement_attachments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public select on announcement_attachments" ON public.announcement_attachments;
DROP POLICY IF EXISTS "announcement_attachments_select_tenant" ON public.announcement_attachments;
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

DROP POLICY IF EXISTS "Staff manage announcement_attachments" ON public.announcement_attachments;
CREATE POLICY "Staff manage announcement_attachments" ON public.announcement_attachments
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

-- ------------------------------------------------------------------------------
-- 3. Strict multi-tenant & owner RLS on suggestion_attachments & suggestion_replies
-- ------------------------------------------------------------------------------
ALTER TABLE public.suggestion_attachments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view suggestion attachments" ON public.suggestion_attachments;
DROP POLICY IF EXISTS "suggestion_attachments_select_tenant" ON public.suggestion_attachments;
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

DROP POLICY IF EXISTS "Students can insert suggestion attachments" ON public.suggestion_attachments;
CREATE POLICY "Students can insert suggestion attachments" ON public.suggestion_attachments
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

ALTER TABLE public.suggestion_replies ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can view suggestion replies" ON public.suggestion_replies;
DROP POLICY IF EXISTS "users_see_suggestion_replies" ON public.suggestion_replies;
DROP POLICY IF EXISTS "users_suggestion_replies_select" ON public.suggestion_replies;
DROP POLICY IF EXISTS "users_view_suggestion_replies" ON public.suggestion_replies;
DROP POLICY IF EXISTS "suggestion_replies_select_tenant" ON public.suggestion_replies;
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

-- ------------------------------------------------------------------------------
-- 4. Optional app_settings multi-tenant guard (if table exists in DB)
-- ------------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'app_settings'
  ) THEN
    EXECUTE 'ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY';
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'app_settings' AND column_name = 'school_id'
    ) THEN
      EXECUTE 'DROP POLICY IF EXISTS "app_settings_select_tenant" ON public.app_settings';
      EXECUTE 'CREATE POLICY "app_settings_select_tenant" ON public.app_settings FOR SELECT TO authenticated USING (school_id = (SELECT public.get_user_school_id()) OR (SELECT public.is_super_admin()))';
      EXECUTE 'DROP POLICY IF EXISTS "app_settings_manage_tenant" ON public.app_settings';
      EXECUTE 'CREATE POLICY "app_settings_manage_tenant" ON public.app_settings FOR ALL TO authenticated USING (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin())) WITH CHECK (((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id())) OR (SELECT public.is_super_admin()))';
    END IF;
  END IF;
END $$;

-- ------------------------------------------------------------------------------
-- 5. Hardened SECURITY DEFINER student & curriculum RPCs (caller + school bound)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_student_context(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_result jsonb;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL THEN
    RETURN NULL;
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.is_school_admin()
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN NULL;
  END IF;

  SELECT jsonb_build_object(
    'user', jsonb_build_object(
      'id', u.id,
      'school_id', u.school_id,
      'role', u.role,
      'full_name', u.full_name,
      'email', u.email,
      'student_code', u.student_code
    ),
    'enrollment', jsonb_build_object(
      'id', e.id,
      'class_id', e.class_id,
      'group_id', e.group_id,
      'academic_year_id', e.academic_year_id,
      'is_active', e.is_active,
      'student_code', e.student_code
    ),
    'class', jsonb_build_object(
      'id', c.id,
      'name', c.name,
      'niveau_id', c.niveau_id,
      'section_id', c.section_id,
      'room', c.room
    ),
    'niveau', jsonb_build_object(
      'id', n.id,
      'code', n.code,
      'name', n.name,
      'cycle', n.cycle,
      'has_sections', n.has_sections
    ),
    'section', CASE
      WHEN s.id IS NOT NULL THEN jsonb_build_object(
        'id', s.id,
        'code', s.code,
        'name', s.name
      )
      ELSE NULL
    END,
    'academic_year', jsonb_build_object(
      'id', ay.id,
      'name', ay.name,
      'is_current', ay.is_current,
      'start_date', ay.start_date,
      'end_date', ay.end_date
    ),
    'school_id', u.school_id
  )
  INTO v_result
  FROM public.users u
  LEFT JOIN public.enrollments e
    ON e.user_id = u.id
   AND e.is_active = true
   AND e.school_id = u.school_id
  LEFT JOIN public.academic_years ay
    ON e.academic_year_id = ay.id
   AND ay.school_id = u.school_id
   AND ay.is_current = true
  LEFT JOIN public.classes c
    ON e.class_id = c.id
   AND c.school_id = u.school_id
  LEFT JOIN public.niveaux n ON c.niveau_id = n.id
  LEFT JOIN public.sections s ON c.section_id = s.id
  WHERE u.id = p_user_id
  LIMIT 1;

  RETURN v_result;
END $$;

CREATE OR REPLACE FUNCTION public.get_curriculum_for_niveau_section(
  p_school_id uuid,
  p_niveau_id uuid,
  p_section_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_caller IS NULL OR p_school_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  IF NOT (public.is_super_admin() OR p_school_id = public.get_user_school_id()) THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'curriculum_id', cur.id,
      'subject_id', cur.subject_id,
      'subject_code', subj.code,
      'subject_name', subj.name,
      'subject_name_ar', subj.name_ar,
      'subject_name_en', subj.name_en,
      'subject_category', subj.category,
      'subject_color', subj.color,
      'coefficient', cur.coefficient,
      'exam_types', cur.exam_types,
      'is_mandatory', cur.is_mandatory,
      'is_active', cur.is_active
    ) ORDER BY subj.display_order, cur.coefficient DESC, subj.name
  )
  INTO v_result
  FROM public.curriculum cur
  JOIN public.subjects subj ON cur.subject_id = subj.id
  WHERE cur.school_id = p_school_id
    AND subj.school_id = p_school_id
    AND cur.niveau_id = p_niveau_id
    AND (
      (p_section_id IS NULL AND cur.section_id IS NULL)
      OR cur.section_id = p_section_id
    )
    AND cur.is_active = true
    AND subj.is_active = true;

  RETURN COALESCE(v_result, '[]'::jsonb);
END $function$;

CREATE OR REPLACE FUNCTION public.get_absences_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_enrollment record;
  v_result jsonb;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL OR p_semester_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.get_user_role() IN ('admin', 'staff', 'owner', 'teacher')
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT e.id, e.class_id, u.school_id
  INTO v_enrollment
  FROM public.users u
  JOIN public.enrollments e ON e.user_id = u.id
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE u.id = p_user_id
    AND e.is_active = true
    AND e.school_id = u.school_id
    AND ay.school_id = u.school_id
    AND sem.school_id = u.school_id
    AND sem.id = p_semester_id
  LIMIT 1;

  IF v_enrollment IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'subject_offering_id', so.id,
      'subject_code', subj.code,
      'subject_name', subj.name,
      'total_hours', so.total_hours,
      'total_absent_hours', COALESCE(abs_sum.total_absent, 0),
      'absence_percent', CASE
        WHEN so.total_hours > 0 THEN
          ROUND((COALESCE(abs_sum.total_absent, 0) / so.total_hours) * 100, 2)
        ELSE 0
      END,
      'absences', COALESCE(abs_list.records, '[]'::jsonb)
    )
  )
  INTO v_result
  FROM public.subject_offerings so
  JOIN public.subjects subj ON so.subject_id = subj.id
  LEFT JOIN (
    SELECT ar.subject_offering_id, SUM(ar.hours_absent) AS total_absent
    FROM public.absence_records ar
    WHERE ar.enrollment_id = v_enrollment.id
    GROUP BY ar.subject_offering_id
  ) abs_sum ON abs_sum.subject_offering_id = so.id
  LEFT JOIN (
    SELECT ar.subject_offering_id,
           jsonb_agg(jsonb_build_object(
             'id', ar.id,
             'date', ar.date,
             'hours_absent', ar.hours_absent,
             'session_type', ar.session_type,
             'justified', ar.justified,
             'reason', ar.reason
           ) ORDER BY ar.date DESC) AS records
    FROM public.absence_records ar
    WHERE ar.enrollment_id = v_enrollment.id
    GROUP BY ar.subject_offering_id
  ) abs_list ON abs_list.subject_offering_id = so.id
  WHERE so.semester_id = p_semester_id
    AND so.class_id = v_enrollment.class_id
    AND so.school_id = v_enrollment.school_id
    AND so.is_active = true;

  RETURN COALESCE(v_result, '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.get_results_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_enrollment record;
  v_subjects jsonb;
  v_general_avg numeric;
  v_total_coef numeric;
  v_weighted_sum numeric;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL OR p_semester_id IS NULL THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.get_user_role() IN ('admin', 'staff', 'owner', 'teacher')
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  SELECT e.id, e.class_id, u.school_id
  INTO v_enrollment
  FROM public.users u
  JOIN public.enrollments e ON e.user_id = u.id
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE u.id = p_user_id
    AND e.is_active = true
    AND e.school_id = u.school_id
    AND ay.school_id = u.school_id
    AND sem.school_id = u.school_id
    AND sem.id = p_semester_id
  LIMIT 1;

  IF v_enrollment IS NULL THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  SELECT jsonb_agg(subj_data.record ORDER BY subj_data.display_order, subj_data.coefficient DESC, subj_data.subject_name)
  INTO v_subjects
  FROM (
    SELECT
      subj.display_order,
      so.coefficient,
      subj.name AS subject_name,
      jsonb_build_object(
        'subject_offering_id', so.id,
        'subject_code', subj.code,
        'subject_name', subj.name,
        'subject_name_ar', subj.name_ar,
        'subject_name_en', subj.name_en,
        'subject_category', subj.category,
        'coefficient', so.coefficient,
        'components', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'component_id', gc.id,
            'component_name', gc.name,
            'weight_percent', gc.weight_percent,
            'grade_value', g.grade_value,
            'status', COALESCE(g.status::text, 'ND')
          ) ORDER BY gc.weight_percent DESC)
          FROM public.grade_components gc
          LEFT JOIN public.grades g ON g.component_id = gc.id
            AND g.enrollment_id = v_enrollment.id
          WHERE gc.subject_offering_id = so.id
        ), '[]'::jsonb),
        'average', (
          SELECT CASE
            WHEN SUM(CASE WHEN g.grade_value IS NOT NULL THEN gc.weight_percent ELSE 0 END) > 0
            THEN ROUND(
              SUM(CASE WHEN g.grade_value IS NOT NULL THEN g.grade_value * gc.weight_percent ELSE 0 END) /
              SUM(CASE WHEN g.grade_value IS NOT NULL THEN gc.weight_percent ELSE 0 END), 2
            )
            ELSE NULL
          END
          FROM public.grade_components gc
          LEFT JOIN public.grades g ON g.component_id = gc.id
            AND g.enrollment_id = v_enrollment.id
          WHERE gc.subject_offering_id = so.id
        )
      ) AS record
    FROM public.subject_offerings so
    JOIN public.subjects subj ON so.subject_id = subj.id
    WHERE so.semester_id = p_semester_id
      AND so.class_id = v_enrollment.class_id
      AND so.school_id = v_enrollment.school_id
      AND so.is_active = true
  ) subj_data;

  SELECT
    SUM(CASE WHEN (rec->>'average') IS NOT NULL
        THEN (rec->>'average')::numeric * (rec->>'coefficient')::numeric
        ELSE 0 END),
    SUM(CASE WHEN (rec->>'average') IS NOT NULL
        THEN (rec->>'coefficient')::numeric
        ELSE 0 END)
  INTO v_weighted_sum, v_total_coef
  FROM jsonb_array_elements(COALESCE(v_subjects, '[]'::jsonb)) rec;

  v_general_avg := CASE
    WHEN v_total_coef > 0 THEN ROUND(v_weighted_sum / v_total_coef, 2)
    ELSE NULL
  END;

  RETURN jsonb_build_object(
    'subjects', COALESCE(v_subjects, '[]'::jsonb),
    'general_average', v_general_avg,
    'total_coefficient', v_total_coef
  );
END $function$;

CREATE OR REPLACE FUNCTION public.get_timetable_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_enrollment record;
  v_result jsonb;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL OR p_semester_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.get_user_role() IN ('admin', 'staff', 'owner', 'teacher')
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT e.id, e.class_id, e.group_id, u.school_id
  INTO v_enrollment
  FROM public.users u
  JOIN public.enrollments e ON e.user_id = u.id
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE u.id = p_user_id
    AND e.is_active = true
    AND e.school_id = u.school_id
    AND ay.school_id = u.school_id
    AND sem.school_id = u.school_id
    AND sem.id = p_semester_id
  LIMIT 1;

  IF v_enrollment IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'id', ts.id,
      'subject_offering_id', ts.subject_offering_id,
      'day_of_week', ts.day_of_week,
      'start_time', ts.start_time,
      'end_time', ts.end_time,
      'room', ts.room,
      'teacher_name', CASE
        WHEN u_so.id IS NOT NULL AND u_so.visible_in_student_app = false THEN NULL
        WHEN EXISTS (
          SELECT 1
          FROM public.teacher_assignments ta
          JOIN public.users u_ta ON u_ta.id = ta.teacher_id
          WHERE ta.subject_id = so.subject_id
            AND ta.class_id = so.class_id
            AND ta.school_id = so.school_id
            AND ta.is_active = true
            AND u_ta.visible_in_student_app = false
        ) THEN NULL
        WHEN ts.teacher_name IS NOT NULL AND EXISTS (
          SELECT 1
          FROM public.users hu
          WHERE hu.school_id = so.school_id
            AND hu.role = 'teacher'::public.user_role
            AND hu.visible_in_student_app = false
            AND LOWER(TRIM(hu.full_name)) = LOWER(TRIM(ts.teacher_name))
        ) THEN NULL
        ELSE ts.teacher_name
      END,
      'session_type', ts.session_type,
      'subject_code', subj.code,
      'subject_name', subj.name,
      'subject_name_ar', subj.name_ar,
      'subject_name_en', subj.name_en,
      'subject_color', subj.color,
      'group_id', ts.group_id
    ) ORDER BY
      CASE ts.day_of_week
        WHEN 'monday' THEN 1
        WHEN 'tuesday' THEN 2
        WHEN 'wednesday' THEN 3
        WHEN 'thursday' THEN 4
        WHEN 'friday' THEN 5
        WHEN 'saturday' THEN 6
        WHEN 'sunday' THEN 7
      END,
      ts.start_time
  )
  INTO v_result
  FROM public.timetable_slots ts
  JOIN public.subject_offerings so ON ts.subject_offering_id = so.id
  JOIN public.subjects subj ON so.subject_id = subj.id
  LEFT JOIN public.users u_so ON u_so.id = so.teacher_id
  WHERE so.semester_id = p_semester_id
    AND so.class_id = v_enrollment.class_id
    AND so.school_id = v_enrollment.school_id
    AND (ts.group_id IS NULL OR ts.group_id = v_enrollment.group_id);

  RETURN COALESCE(v_result, '[]'::jsonb);
END $function$;

CREATE OR REPLACE FUNCTION public.get_payments_for_student(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_result jsonb;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.is_school_admin()
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'plan_id', pp.id,
      'plan_type', pp.plan_type,
      'amount_total', pp.amount_total,
      'currency', pp.currency,
      'description', pp.description,
      'academic_year', ay.name,
      'payments', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'id', p.id,
          'amount', p.amount,
          'due_date', p.due_date,
          'paid_at', p.paid_at,
          'method', p.method,
          'status', p.status,
          'reference', p.reference,
          'notes', p.notes
        ) ORDER BY p.due_date)
        FROM public.payments p
        WHERE p.payment_plan_id = pp.id
      ), '[]'::jsonb),
      'total_paid', (
        SELECT COALESCE(SUM(p.amount), 0)
        FROM public.payments p
        WHERE p.payment_plan_id = pp.id AND p.status = 'paid'
      ),
      'remaining', pp.amount_total - COALESCE((
        SELECT SUM(p.amount)
        FROM public.payments p
        WHERE p.payment_plan_id = pp.id AND p.status = 'paid'
      ), 0)
    )
  )
  INTO v_result
  FROM public.payment_plans pp
  JOIN public.enrollments e ON pp.enrollment_id = e.id
  JOIN public.users u ON e.user_id = u.id
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  WHERE e.user_id = p_user_id
    AND e.is_active = true
    AND e.school_id = u.school_id
    AND ay.school_id = u.school_id;

  RETURN COALESCE(v_result, '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.get_semesters_for_academic_year(p_academic_year_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller uuid := auth.uid();
BEGIN
  IF v_caller IS NULL OR p_academic_year_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(
      jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'number', s.number,
        'start_date', s.start_date,
        'end_date', s.end_date
      ) ORDER BY s.number
    )
    FROM public.semesters s
    JOIN public.academic_years ay ON ay.id = s.academic_year_id
    WHERE s.academic_year_id = p_academic_year_id
      AND s.school_id = ay.school_id
      AND (
        ay.school_id = public.get_user_school_id()
        OR public.is_super_admin()
      )
  ), '[]'::jsonb);
END $$;
