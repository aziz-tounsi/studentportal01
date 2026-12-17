-- Migration 071: Phone/identifier student login support + teacher visibility in student app

-- 1. Add teacher visibility column on public.users (default visible = true)
ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS visible_in_student_app BOOLEAN NOT NULL DEFAULT true;

-- 2. Helpful indexes for fast phone lookup and teacher visibility filtering
CREATE INDEX IF NOT EXISTS idx_users_phone_digits_last8
  ON public.users ((right(regexp_replace(COALESCE(phone, ''), '\D', '', 'g'), 8)))
  WHERE phone IS NOT NULL AND phone <> '';

CREATE INDEX IF NOT EXISTS idx_users_teacher_visibility
  ON public.users (school_id, role, visible_in_student_app)
  WHERE role = 'teacher'::public.user_role;

-- 3. Update SELECT RLS policy on public.users:
--    - Admin dashboard (super_admin + school admins) sees all teachers regardless of visibility.
--    - Students only see teacher rows where visible_in_student_app = true.
DROP POLICY IF EXISTS users_select_tenant_isolation ON public.users;
CREATE POLICY users_select_tenant_isolation
ON public.users
FOR SELECT
TO authenticated
USING (
  (id = (SELECT auth.uid() AS uid))
  OR (SELECT public.is_super_admin())
  OR (
    school_id = (SELECT public.get_user_school_id())
    AND school_id IS NOT NULL
    AND (
      (SELECT public.is_school_admin())
      OR role <> 'teacher'::public.user_role
      OR visible_in_student_app = true
    )
  )
);

-- 4. Protect visible_in_student_app against non-admin self-modification
CREATE OR REPLACE FUNCTION public.prevent_user_privilege_escalation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_is_super BOOLEAN;
BEGIN
  IF current_setting('app.bypass_privilege_check', true) = 'on' OR auth.role() = 'service_role' THEN
    RETURN NEW;
  END IF;

  v_is_super := public.is_super_admin();
  IF v_is_super THEN
    RETURN NEW;
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    RAISE EXCEPTION 'P0002: Security violation: Changing user role is strictly restricted to platform administrators.';
  END IF;

  IF NEW.school_id IS DISTINCT FROM OLD.school_id THEN
    RAISE EXCEPTION 'P0002: Security violation: Altering tenant assignment is prohibited.';
  END IF;

  IF NEW.account_status IS DISTINCT FROM OLD.account_status AND NOT public.is_school_admin() THEN
    RAISE EXCEPTION 'P0002: Security violation: Account status is controlled exclusively by school administrators.';
  END IF;

  IF NEW.is_active IS DISTINCT FROM OLD.is_active AND NOT public.is_school_admin() THEN
    RAISE EXCEPTION 'P0002: Security violation: Cannot alter active status.';
  END IF;

  IF NEW.visible_in_student_app IS DISTINCT FROM OLD.visible_in_student_app AND NOT public.is_school_admin() THEN
    RAISE EXCEPTION 'P0002: Security violation: Teacher visibility is controlled exclusively by school administrators.';
  END IF;

  RETURN NEW;
END;
$function$;

-- 5. Service-role-only lookup helper for Edge Function student-login
CREATE OR REPLACE FUNCTION public.find_student_login_candidates(p_identifier TEXT)
RETURNS TABLE (
  id UUID,
  school_id UUID,
  email TEXT,
  full_name TEXT,
  phone TEXT,
  student_code TEXT,
  niveau_code TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_raw    TEXT := LOWER(TRIM(COALESCE(p_identifier, '')));
  v_digits TEXT := regexp_replace(COALESCE(p_identifier, ''), '\D', '', 'g');
  v_local  TEXT;
BEGIN
  IF v_raw = '' THEN
    RETURN;
  END IF;

  -- Strip optional Tunisia country prefix (00216 / 216) when normalizing 8-digit local numbers
  v_local := v_digits;
  IF v_local LIKE '00216%' AND length(v_local) > 5 THEN
    v_local := substr(v_local, 6);
  ELSIF v_local LIKE '216%' AND length(v_local) >= 11 THEN
    v_local := substr(v_local, 4);
  END IF;

  RETURN QUERY
  SELECT
    u.id,
    u.school_id,
    u.email::TEXT,
    u.full_name::TEXT,
    u.phone::TEXT,
    u.student_code::TEXT,
    u.niveau_code::TEXT
  FROM public.users u
  WHERE u.role = 'student'::public.user_role
    AND COALESCE(u.is_active, true) = true
    AND (
      LOWER(u.email) = v_raw
      OR (u.student_code IS NOT NULL AND LOWER(u.student_code) = v_raw)
      OR (
        v_digits <> ''
        AND COALESCE(u.phone, '') <> ''
        AND (
          regexp_replace(u.phone, '\D', '', 'g') = v_digits
          OR (
            length(v_local) >= 7
            AND (
              CASE
                WHEN regexp_replace(u.phone, '\D', '', 'g') LIKE '00216%' THEN substr(regexp_replace(u.phone, '\D', '', 'g'), 6)
                WHEN regexp_replace(u.phone, '\D', '', 'g') LIKE '216%' AND length(regexp_replace(u.phone, '\D', '', 'g')) >= 11 THEN substr(regexp_replace(u.phone, '\D', '', 'g'), 4)
                ELSE regexp_replace(u.phone, '\D', '', 'g')
              END
            ) = v_local
          )
        )
      )
    )
  ORDER BY u.created_at ASC, u.id ASC;
END;
$function$;

REVOKE ALL ON FUNCTION public.find_student_login_candidates(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.find_student_login_candidates(TEXT) TO service_role;

-- 6. Extend create_password_reset_request to also support unique phone lookup
CREATE OR REPLACE FUNCTION public.create_password_reset_request(p_email TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_identifier TEXT := LOWER(TRIM(COALESCE(p_email, '')));
  v_digits     TEXT := regexp_replace(COALESCE(p_email, ''), '\D', '', 'g');
  v_user       RECORD;
  v_phone_cnt  INT := 0;
  v_req_id     UUID;
  v_token      TEXT;
BEGIN
  IF v_identifier = '' THEN
    RAISE EXCEPTION 'Email, phone or matricule is required';
  END IF;

  SELECT id, email, full_name, school_id
  INTO v_user
  FROM public.users
  WHERE LOWER(email) = v_identifier
     OR LOWER(COALESCE(student_code, '')) = v_identifier
  LIMIT 1;

  IF v_user.id IS NULL AND length(v_digits) >= 7 THEN
    SELECT count(*)
    INTO v_phone_cnt
    FROM public.find_student_login_candidates(v_digits);

    IF v_phone_cnt = 1 THEN
      SELECT c.id, c.email, c.full_name, c.school_id
      INTO v_user
      FROM public.find_student_login_candidates(v_digits) c
      LIMIT 1;
    END IF;
  END IF;

  -- Close prior open requests for this student/identifier so an old approval cannot be hijacked
  UPDATE public.password_reset_requests
  SET status = 'rejected',
      processed_at = NOW(),
      admin_notes = COALESCE(admin_notes, 'Remplacée par une nouvelle demande'),
      student_notified_at = NOW()
  WHERE status IN ('pending', 'approved')
    AND (
      (v_user.id IS NOT NULL AND user_id = v_user.id)
      OR LOWER(email) = LOWER(COALESCE(v_user.email, v_identifier))
    );

  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');

  INSERT INTO public.password_reset_requests (
    id,
    user_id,
    school_id,
    email,
    full_name,
    status,
    reset_token,
    requested_at,
    created_at
  )
  VALUES (
    gen_random_uuid(),
    v_user.id,
    v_user.school_id,
    COALESCE(v_user.email, v_identifier),
    COALESCE(v_user.full_name, 'Élève (' || v_identifier || ')'),
    'pending',
    v_token,
    NOW(),
    NOW()
  )
  RETURNING id INTO v_req_id;

  RETURN jsonb_build_object(
    'success', true,
    'request_id', v_req_id,
    'reset_token', v_token,
    'status', 'pending',
    'email', COALESCE(v_user.email, v_identifier),
    'account_linked', v_user.id IS NOT NULL,
    'message', CASE
      WHEN v_user.id IS NOT NULL
        THEN 'Demande enregistrée. L''administration traitera votre demande.'
      ELSE 'Demande enregistrée. Aucun compte immédiatement associé, l''administration vérifiera manuellement.'
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_password_reset_request(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_password_reset_request(TEXT) TO anon, authenticated;

-- 7. Update get_timetable_for_student_semester so invisible teachers have teacher_name = NULL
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
      'teacher_name', CASE
        WHEN u_so.id IS NOT NULL AND u_so.visible_in_student_app = false THEN NULL
        WHEN EXISTS (
          SELECT 1
          FROM public.teacher_assignments ta
          JOIN public.users u_ta ON u_ta.id = ta.teacher_id
          WHERE ta.subject_id = so.subject_id
            AND ta.class_id = so.class_id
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
    AND (ts.group_id IS NULL OR ts.group_id = v_enrollment.group_id);

  RETURN COALESCE(v_result, '[]'::jsonb);
END $function$;

-- 8. Scoped mask check so student announcements can strip invisible teacher creators/names without leaking hidden teacher lists
CREATE OR REPLACE FUNCTION public.get_hidden_teacher_mask_matches(
  p_creator_ids UUID[] DEFAULT '{}',
  p_names TEXT[] DEFAULT '{}'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_school_id UUID := public.get_user_school_id();
  v_hidden_creators UUID[] := '{}';
  v_hidden_names TEXT[] := '{}';
BEGIN
  IF v_school_id IS NULL THEN
    RETURN jsonb_build_object(
      'hidden_creator_ids', '[]'::jsonb,
      'hidden_names', '[]'::jsonb
    );
  END IF;

  IF COALESCE(array_length(p_creator_ids, 1), 0) > 0 THEN
    SELECT COALESCE(array_agg(u.id), '{}')
    INTO v_hidden_creators
    FROM public.users u
    WHERE u.school_id = v_school_id
      AND u.role = 'teacher'::public.user_role
      AND u.visible_in_student_app = false
      AND u.id = ANY(p_creator_ids);
  END IF;

  IF COALESCE(array_length(p_names, 1), 0) > 0 THEN
    SELECT COALESCE(array_agg(DISTINCT LOWER(TRIM(u.full_name))), '{}')
    INTO v_hidden_names
    FROM public.users u
    WHERE u.school_id = v_school_id
      AND u.role = 'teacher'::public.user_role
      AND u.visible_in_student_app = false
      AND EXISTS (
        SELECT 1
        FROM unnest(p_names) n
        WHERE LOWER(TRIM(n)) = LOWER(TRIM(u.full_name))
      );
  END IF;

  RETURN jsonb_build_object(
    'hidden_creator_ids', to_jsonb(v_hidden_creators),
    'hidden_names', to_jsonb(v_hidden_names)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_hidden_teacher_mask_matches(UUID[], TEXT[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_hidden_teacher_mask_matches(UUID[], TEXT[]) TO authenticated;
