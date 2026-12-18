-- ==============================================================================
-- Migration 079:
-- 1. Add name_ar and name_en columns to public.grade_components and backfill
--    from matching per-school exam_types rows.
-- 2. Update get_absences_for_student_semester to expose subject_name_ar and
--    subject_name_en while preserving 074's strict tenant isolation.
-- 3. Update get_results_for_student_semester to expose component_name_ar and
--    component_name_en (resolved from gc.name_ar or school exam_types.name_ar)
--    while preserving 074's strict tenant isolation.
-- 4. Enable REPLICA IDENTITY FULL and add public.app_settings & public.schools
--    to supabase_realtime for instant student-app updates.
-- ==============================================================================

ALTER TABLE public.grade_components
  ADD COLUMN IF NOT EXISTS name_ar TEXT,
  ADD COLUMN IF NOT EXISTS name_en TEXT;

UPDATE public.grade_components gc
SET
  name_ar = COALESCE(
    NULLIF(TRIM(gc.name_ar), ''),
    (
      SELECT NULLIF(TRIM(e.name_ar), '')
      FROM public.exam_types e
      WHERE e.school_id = so.school_id
        AND e.is_active = true
        AND (
          UPPER(COALESCE(e.code, '')) = UPPER(gc.name::TEXT)
          OR (gc.name::TEXT = 'CC' AND UPPER(COALESCE(e.code, '')) IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'))
          OR (gc.name::TEXT = 'ORALE' AND UPPER(COALESCE(e.code, '')) IN ('ORALE', 'ORAL', 'TP_ORAL'))
          OR (gc.name::TEXT = 'SYNTHESE' AND UPPER(COALESCE(e.code, '')) IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'))
          OR (gc.name::TEXT = 'TP' AND UPPER(COALESCE(e.code, '')) IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB'))
          OR (gc.name::TEXT = 'EXAMEN' AND UPPER(COALESCE(e.code, '')) IN ('EXAMEN', 'EXAM', 'FINAL'))
        )
      ORDER BY (UPPER(COALESCE(e.code, '')) = UPPER(gc.name::TEXT)) DESC, e.id ASC
      LIMIT 1
    )
  ),
  name_en = COALESCE(
    NULLIF(TRIM(gc.name_en), ''),
    (
      SELECT NULLIF(TRIM(e.name_en), '')
      FROM public.exam_types e
      WHERE e.school_id = so.school_id
        AND e.is_active = true
        AND (
          UPPER(COALESCE(e.code, '')) = UPPER(gc.name::TEXT)
          OR (gc.name::TEXT = 'CC' AND UPPER(COALESCE(e.code, '')) IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'))
          OR (gc.name::TEXT = 'ORALE' AND UPPER(COALESCE(e.code, '')) IN ('ORALE', 'ORAL', 'TP_ORAL'))
          OR (gc.name::TEXT = 'SYNTHESE' AND UPPER(COALESCE(e.code, '')) IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'))
          OR (gc.name::TEXT = 'TP' AND UPPER(COALESCE(e.code, '')) IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB'))
          OR (gc.name::TEXT = 'EXAMEN' AND UPPER(COALESCE(e.code, '')) IN ('EXAMEN', 'EXAM', 'FINAL'))
        )
      ORDER BY (UPPER(COALESCE(e.code, '')) = UPPER(gc.name::TEXT)) DESC, e.id ASC
      LIMIT 1
    )
  )
FROM public.subject_offerings so
WHERE gc.subject_offering_id = so.id
  AND (
    NULLIF(TRIM(gc.name_ar), '') IS NULL
    OR NULLIF(TRIM(gc.name_en), '') IS NULL
  );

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
      'subject_name_ar', subj.name_ar,
      'subject_name_en', subj.name_en,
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
            'component_name_ar', COALESCE(
              NULLIF(TRIM(gc.name_ar), ''),
              (
                SELECT NULLIF(TRIM(et.name_ar), '')
                FROM public.exam_types et
                WHERE et.school_id = v_enrollment.school_id
                  AND et.is_active = true
                  AND (
                    UPPER(COALESCE(et.code, '')) = UPPER(gc.name::TEXT)
                    OR (gc.name::TEXT = 'CC' AND UPPER(COALESCE(et.code, '')) IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'))
                    OR (gc.name::TEXT = 'ORALE' AND UPPER(COALESCE(et.code, '')) IN ('ORALE', 'ORAL', 'TP_ORAL'))
                    OR (gc.name::TEXT = 'SYNTHESE' AND UPPER(COALESCE(et.code, '')) IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'))
                    OR (gc.name::TEXT = 'TP' AND UPPER(COALESCE(et.code, '')) IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB'))
                    OR (gc.name::TEXT = 'EXAMEN' AND UPPER(COALESCE(et.code, '')) IN ('EXAMEN', 'EXAM', 'FINAL'))
                  )
                ORDER BY (UPPER(COALESCE(et.code, '')) = UPPER(gc.name::TEXT)) DESC, et.id ASC
                LIMIT 1
              )
            ),
            'component_name_en', COALESCE(
              NULLIF(TRIM(gc.name_en), ''),
              (
                SELECT NULLIF(TRIM(et.name_en), '')
                FROM public.exam_types et
                WHERE et.school_id = v_enrollment.school_id
                  AND et.is_active = true
                  AND (
                    UPPER(COALESCE(et.code, '')) = UPPER(gc.name::TEXT)
                    OR (gc.name::TEXT = 'CC' AND UPPER(COALESCE(et.code, '')) IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'))
                    OR (gc.name::TEXT = 'ORALE' AND UPPER(COALESCE(et.code, '')) IN ('ORALE', 'ORAL', 'TP_ORAL'))
                    OR (gc.name::TEXT = 'SYNTHESE' AND UPPER(COALESCE(et.code, '')) IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'))
                    OR (gc.name::TEXT = 'TP' AND UPPER(COALESCE(et.code, '')) IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB'))
                    OR (gc.name::TEXT = 'EXAMEN' AND UPPER(COALESCE(et.code, '')) IN ('EXAMEN', 'EXAM', 'FINAL'))
                  )
                ORDER BY (UPPER(COALESCE(et.code, '')) = UPPER(gc.name::TEXT)) DESC, et.id ASC
                LIMIT 1
              )
            ),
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

ALTER TABLE public.app_settings REPLICA IDENTITY FULL;
ALTER TABLE public.schools REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'app_settings'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.app_settings;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'schools'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.schools;
  END IF;
END $$;
