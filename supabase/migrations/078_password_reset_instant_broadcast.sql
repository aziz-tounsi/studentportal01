-- Migration 078: Include full_name in create_password_reset_request return payload for instant Realtime broadcast notifications.
CREATE OR REPLACE FUNCTION public.create_password_reset_request(p_email TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_raw        TEXT := TRIM(COALESCE(p_email, ''));
  v_identifier TEXT := LOWER(v_raw);
  v_digits     TEXT := regexp_replace(v_raw, '\D', '', 'g');
  v_is_email   BOOLEAN := false;
  v_is_phone   BOOLEAN := false;
  v_user       RECORD;
  v_phone_cnt  INT := 0;
  v_school_cnt INT := 0;
  v_req_id     UUID;
  v_token      TEXT;
  v_display    TEXT;
BEGIN
  IF v_raw = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'error_code', 'invalid_format',
      'message', 'Veuillez saisir votre adresse email ou numéro de téléphone.'
    );
  END IF;

  v_is_email := (v_raw ~* '^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$');
  v_is_phone := (
    NOT v_is_email
    AND v_raw ~ '^[\d\s+\-().]+$'
    AND length(v_digits) BETWEEN 7 AND 15
  );

  IF NOT v_is_email AND NOT v_is_phone THEN
    RETURN jsonb_build_object(
      'success', false,
      'error_code', 'invalid_format',
      'message', 'Veuillez saisir une adresse email valide ou un numéro de téléphone valide.'
    );
  END IF;

  IF v_is_email THEN
    SELECT u.id, u.email, u.full_name, u.school_id
    INTO v_user
    FROM public.users u
    JOIN public.schools s ON s.id = u.school_id AND COALESCE(s.is_active, true) = true
    WHERE u.role = 'student'::public.user_role
      AND COALESCE(u.is_active, true) = true
      AND LOWER(u.email) = v_identifier
    LIMIT 1;
  ELSIF v_is_phone THEN
    SELECT count(*), count(DISTINCT c.school_id)
    INTO v_phone_cnt, v_school_cnt
    FROM public.find_student_login_candidates(v_digits) c
    JOIN public.schools s ON s.id = c.school_id AND COALESCE(s.is_active, true) = true;

    IF v_phone_cnt = 1 AND v_school_cnt = 1 THEN
      SELECT c.id, c.email, c.full_name, c.school_id
      INTO v_user
      FROM public.find_student_login_candidates(v_digits) c
      JOIN public.schools s ON s.id = c.school_id AND COALESCE(s.is_active, true) = true
      LIMIT 1;
    END IF;
  END IF;

  IF v_user.id IS NULL OR v_user.school_id IS NULL THEN
    RETURN jsonb_build_object(
      'success', true,
      'request_created', false,
      'status', 'submitted',
      'message', 'Votre demande de réinitialisation a été envoyée.'
    );
  END IF;

  UPDATE public.password_reset_requests
  SET status = 'rejected',
      processed_at = NOW(),
      admin_notes = COALESCE(admin_notes, 'Remplacée par une nouvelle demande'),
      student_notified_at = NOW()
  WHERE status IN ('pending', 'approved')
    AND user_id = v_user.id
    AND school_id = v_user.school_id;

  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  v_display := COALESCE(NULLIF(TRIM(v_user.full_name), ''), v_user.email);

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
    v_display,
    'pending',
    v_token,
    NOW(),
    NOW()
  )
  RETURNING id INTO v_req_id;

  RETURN jsonb_build_object(
    'success', true,
    'request_created', true,
    'request_id', v_req_id,
    'reset_token', v_token,
    'status', 'pending',
    'email', v_user.email,
    'full_name', v_display,
    'school_id', v_user.school_id,
    'account_linked', true,
    'message', 'Votre demande de réinitialisation a été envoyée.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_password_reset_request(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_password_reset_request(TEXT) TO anon, authenticated;
