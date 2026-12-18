-- Migration 076:
-- 1. Fix HTTP 400 (22P02 invalid input value for enum user_role: "manager") in admin_process_password_reset_requests
--    by casting caller role::TEXT before IN checks, and preserve email-linked tenant matching.
-- 2. Strictly validate student email / phone / student_code exists in an active school in create_password_reset_request
--    so unknown emails/numbers cannot create password_reset_requests rows.
-- 3. Guarantee REPLICA IDENTITY FULL and supabase_realtime publication membership for instant admin notifications.

-- 1. Fix admin_process_password_reset_requests role cast & tenant scope
CREATE OR REPLACE FUNCTION public.admin_process_password_reset_requests(
  p_request_ids UUID[],
  p_action TEXT,
  p_admin_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_caller    RECORD;
  v_action    TEXT := LOWER(TRIM(COALESCE(p_action, '')));
  v_notes     TEXT := NULLIF(TRIM(COALESCE(p_admin_notes, '')), '');
  v_count     INT := 0;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT id, LOWER(role::TEXT) AS role, school_id, COALESCE(is_active, true) AS is_active
  INTO v_caller
  FROM public.users
  WHERE id = v_caller_id
  LIMIT 1;

  IF NOT FOUND OR NOT v_caller.is_active THEN
    RAISE EXCEPTION 'Caller profile missing or inactive';
  END IF;

  IF v_caller.role NOT IN ('super_admin', 'owner', 'admin', 'staff', 'manager') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  IF v_caller.role <> 'super_admin' THEN
    IF v_caller.school_id IS NULL OR NOT public.is_school_subscription_active(v_caller.school_id) THEN
      RAISE EXCEPTION 'School access is suspended or unassigned';
    END IF;
  END IF;

  IF v_action NOT IN ('approved', 'rejected', 'completed', 'delete') THEN
    RAISE EXCEPTION 'Unsupported action: %', p_action;
  END IF;

  IF p_request_ids IS NULL OR array_length(p_request_ids, 1) IS NULL THEN
    RETURN jsonb_build_object('success', true, 'count', 0);
  END IF;

  IF v_action = 'delete' THEN
    DELETE FROM public.password_reset_requests prr
    WHERE prr.id = ANY(p_request_ids)
      AND (
        v_caller.role = 'super_admin'
        OR prr.school_id = v_caller.school_id
        OR (
          prr.school_id IS NULL
          AND EXISTS (
            SELECT 1 FROM public.users u
            WHERE (
              u.id = prr.user_id
              OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
            )
            AND u.school_id = v_caller.school_id
          )
        )
      );
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'count', v_count);
  END IF;

  -- Link any previously unlinked rows if matching user belongs to caller scope
  IF v_action IN ('approved', 'completed', 'rejected') THEN
    UPDATE public.password_reset_requests prr
    SET user_id = COALESCE(prr.user_id, u.id),
        school_id = COALESCE(prr.school_id, u.school_id),
        full_name = COALESCE(NULLIF(prr.full_name, ''), u.full_name)
    FROM public.users u
    WHERE prr.id = ANY(p_request_ids)
      AND (prr.user_id IS NULL OR prr.school_id IS NULL)
      AND (
        u.id = prr.user_id
        OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
        OR (u.student_code IS NOT NULL AND prr.email IS NOT NULL AND LOWER(u.student_code) = LOWER(prr.email))
      )
      AND (v_caller.role = 'super_admin' OR u.school_id = v_caller.school_id);
  END IF;

  UPDATE public.password_reset_requests prr
  SET status = v_action,
      processed_at = NOW(),
      processed_by = v_caller_id,
      school_id = CASE
        WHEN prr.school_id IS NULL AND v_caller.role <> 'super_admin' THEN v_caller.school_id
        ELSE prr.school_id
      END,
      expires_at = CASE
        WHEN v_action = 'approved' THEN NOW() + INTERVAL '72 hours'
        ELSE prr.expires_at
      END,
      completed_at = CASE
        WHEN v_action = 'completed' THEN NOW()
        ELSE prr.completed_at
      END,
      new_password_sent = (v_action = 'completed'),
      student_notified_at = CASE
        WHEN v_action IN ('approved', 'rejected') THEN NULL
        ELSE prr.student_notified_at
      END,
      admin_notes = CASE
        WHEN v_notes IS NOT NULL THEN v_notes
        WHEN v_action = 'approved' THEN 'Approuvée — l''élève peut définir son nouveau mot de passe'
        ELSE prr.admin_notes
      END
  WHERE prr.id = ANY(p_request_ids)
    AND (
      v_caller.role = 'super_admin'
      OR prr.school_id = v_caller.school_id
      OR (
        prr.school_id IS NULL
        AND EXISTS (
          SELECT 1 FROM public.users u
          WHERE (
            u.id = prr.user_id
            OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
          )
          AND u.school_id = v_caller.school_id
        )
      )
    );

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('success', true, 'count', v_count);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_process_password_reset_requests(UUID[], TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_process_password_reset_requests(UUID[], TEXT, TEXT) TO authenticated;

-- 2. Strict student/school existence validation in create_password_reset_request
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
    RETURN jsonb_build_object(
      'success', false,
      'error_code', 'invalid_input',
      'message', 'Veuillez saisir votre email ou numéro de téléphone.'
    );
  END IF;

  -- Exact email or matricule lookup for active students belonging to an active school
  SELECT u.id, u.email, u.full_name, u.school_id
  INTO v_user
  FROM public.users u
  JOIN public.schools s ON s.id = u.school_id AND COALESCE(s.is_active, true) = true
  WHERE u.role = 'student'::public.user_role
    AND COALESCE(u.is_active, true) = true
    AND (
      LOWER(u.email) = v_identifier
      OR (u.student_code IS NOT NULL AND LOWER(u.student_code) = v_identifier)
    )
  LIMIT 1;

  -- Fallback: normalized phone lookup via find_student_login_candidates
  IF v_user.id IS NULL AND length(v_digits) >= 7 THEN
    SELECT count(*)
    INTO v_phone_cnt
    FROM public.find_student_login_candidates(v_digits) c
    JOIN public.schools s ON s.id = c.school_id AND COALESCE(s.is_active, true) = true;

    IF v_phone_cnt > 1 THEN
      RETURN jsonb_build_object(
        'success', false,
        'error_code', 'ambiguous_phone',
        'message', 'Plusieurs élèves utilisent ce numéro. Veuillez entrer votre adresse email.'
      );
    ELSIF v_phone_cnt = 1 THEN
      SELECT c.id, c.email, c.full_name, c.school_id
      INTO v_user
      FROM public.find_student_login_candidates(v_digits) c
      JOIN public.schools s ON s.id = c.school_id AND COALESCE(s.is_active, true) = true
      LIMIT 1;
    END IF;
  END IF;

  -- Strictly reject unknown accounts: never insert orphaned/unlinked rows
  IF v_user.id IS NULL OR v_user.school_id IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'error_code', 'account_not_found',
      'message', 'Aucun compte élève trouvé dans l''établissement avec cet email ou numéro.'
    );
  END IF;

  -- Close prior open requests for this student so old approvals cannot be hijacked
  UPDATE public.password_reset_requests
  SET status = 'rejected',
      processed_at = NOW(),
      admin_notes = COALESCE(admin_notes, 'Remplacée par une nouvelle demande'),
      student_notified_at = NOW()
  WHERE status IN ('pending', 'approved')
    AND (
      user_id = v_user.id
      OR LOWER(email) = LOWER(v_user.email)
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
    v_user.email,
    COALESCE(NULLIF(TRIM(v_user.full_name), ''), v_user.email),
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
    'email', v_user.email,
    'school_id', v_user.school_id,
    'account_linked', true,
    'message', 'Demande enregistrée. L''administration traitera votre demande.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_password_reset_request(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_password_reset_request(TEXT) TO anon, authenticated;

-- 3. Ensure full Realtime WAL payloads & publication membership on password_reset_requests
ALTER TABLE public.password_reset_requests REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'password_reset_requests'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.password_reset_requests;
  END IF;
END $$;
