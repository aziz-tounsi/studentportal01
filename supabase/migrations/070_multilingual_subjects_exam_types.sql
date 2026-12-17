-- ==============================================================================
-- Migration 070: Multilingual Support (FR / AR / EN) for Subjects & Exam Types
-- ==============================================================================
-- 1. Adds name_en to public.subjects (alongside existing name [FR] and name_ar [AR]).
-- 2. Adds name_ar and name_en to public.exam_types (alongside existing name [FR]).
-- 3. Updates canonical RPCs to expose multilingual subject names cleanly while
--    preserving full backward compatibility.
-- ==============================================================================

ALTER TABLE public.subjects
    ADD COLUMN IF NOT EXISTS name_en TEXT;

ALTER TABLE public.exam_types
    ADD COLUMN IF NOT EXISTS name_ar TEXT,
    ADD COLUMN IF NOT EXISTS name_en TEXT;

-- Update get_curriculum_for_niveau_section to include subject_name_en
CREATE OR REPLACE FUNCTION public.get_curriculum_for_niveau_section(
  p_school_id uuid,
  p_niveau_id uuid,
  p_section_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  v_result jsonb;
BEGIN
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
    AND cur.niveau_id = p_niveau_id
    AND (
      (p_section_id IS NULL AND cur.section_id IS NULL)
      OR cur.section_id = p_section_id
    )
    AND cur.is_active = true
    AND subj.is_active = true;

  RETURN COALESCE(v_result, '[]'::jsonb);
END $function$;

-- Update get_results_for_student_semester to include subject_name_ar and subject_name_en
CREATE OR REPLACE FUNCTION public.get_results_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  v_enrollment record;
  v_subjects jsonb;
  v_general_avg numeric;
  v_total_coef numeric;
  v_weighted_sum numeric;
BEGIN
  SELECT e.id, e.class_id
  INTO v_enrollment
  FROM public.enrollments e
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE e.user_id = p_user_id
    AND e.is_active = true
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

-- Update get_timetable_for_student_semester to include subject_name_ar and subject_name_en
CREATE OR REPLACE FUNCTION public.get_timetable_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  v_enrollment record;
  v_result jsonb;
BEGIN
  SELECT e.id, e.class_id, e.group_id
  INTO v_enrollment
  FROM public.enrollments e
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE e.user_id = p_user_id
    AND e.is_active = true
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
      'teacher_name', ts.teacher_name,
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
  WHERE so.semester_id = p_semester_id
    AND so.class_id = v_enrollment.class_id
    AND (ts.group_id IS NULL OR ts.group_id = v_enrollment.group_id);

  RETURN COALESCE(v_result, '[]'::jsonb);
END $function$;
