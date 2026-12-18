-- Migration 077:
-- 1. Enforce formal email OR valid phone number format only in create_password_reset_request.
-- 2. Prevent account enumeration: return success=true (request_created=false) without inserting
--    anything when no active student in an active school matches, so admin dashboards receive nothing.
-- 3. Strictly route matched requests to the single owning school_id (never broadcast across schools)
--    and tighten password_reset_requests RLS so admins never read school_id IS NULL rows.

-- 1. Backfill any legacy school_id IS NULL rows that can be resolved to a user, then purge unowned rows
UPDATE public.password_reset_requests prr
SET school_id = u.school_id,
    user_id = COALESCE(prr.user_id, u.id)
FROM public.users u
WHERE prr.school_id IS NULL
  AND u.school_id IS NOT NULL
  AND (
    u.id = prr.user_id
    OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
  );

DELETE FROM public.password_reset_requests
WHERE school_id IS NULL;

-- 2. Trigger to ensure school_id is always filled from user_id on direct inserts
CREATE OR REPLACE FUNCTION public.fill_password_reset_request_school_id()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.school_id IS NULL AND NEW.user_id IS NOT NULL THEN
    SELECT school_id INTO NEW.school_id
    FROM public.users
    WHERE id = NEW.user_id
    LIMIT 1;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_password_reset_requests_fill_school ON public.password_reset_requests;
CREATE TRIGGER trg_password_reset_requests_fill_school
  BEFORE INSERT ON public.password_reset_requests
  FOR EACH ROW
  EXECUTE FUNCTION public.fill_password_reset_request_school_id();

-- 3. Tighten RLS policies on password_reset_requests (strict school_id = caller school_id)
DROP POLICY IF EXISTS "password_reset_requests_select_tenant" ON public.password_reset_requests;
CREATE POLICY "password_reset_requests_select_tenant" ON public.password_reset_requests
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id IS NOT NULL
      AND school_id = (SELECT public.get_user_school_id())
    )
  );

DROP POLICY IF EXISTS "password_reset_requests_insert_tenant" ON public.password_reset_requests;
CREATE POLICY "password_reset_requests_insert_tenant" ON public.password_reset_requests
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      user_id = (SELECT auth.uid())
      AND school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
    )
    OR (
      (SELECT public.is_school_admin())
      AND school_id = (SELECT public.get_user_school_id())
      AND school_id IS NOT NULL
    )
  );

DROP POLICY IF EXISTS "password_reset_requests_update_tenant" ON public.password_reset_requests;
CREATE POLICY "password_reset_requests_update_tenant" ON public.password_reset_requests
  FOR UPDATE TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id IS NOT NULL
      AND school_id = (SELECT public.get_user_school_id())
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id IS NOT NULL
      AND school_id = (SELECT public.get_user_school_id())
    )
  );

DROP POLICY IF EXISTS "password_reset_requests_delete_tenant" ON public.password_reset_requests;
CREATE POLICY "password_reset_requests_delete_tenant" ON public.password_reset_requests
  FOR DELETE TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      (SELECT public.is_school_admin())
      AND school_id IS NOT NULL
      AND school_id = (SELECT public.get_user_school_id())
    )
  );

-- 4. Update create_password_reset_request:
--    - Formal email OR phone number ONLY
--    - Non-existent accounts return success=true (request_created=false) and insert NOTHING
--    - Matched student routes strictly to that single student's school_id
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

    -- Strictly require unambiguous single-student / single-school resolution
    IF v_phone_cnt = 1 AND v_school_cnt = 1 THEN
      SELECT c.id, c.email, c.full_name, c.school_id
      INTO v_user
      FROM public.find_student_login_candidates(v_digits) c
      JOIN public.schools s ON s.id = c.school_id AND COALESCE(s.is_active, true) = true
      LIMIT 1;
    END IF;
  END IF;

  -- Do NOT insert into password_reset_requests when no unique school student matches,
  -- while still returning success=true to prevent account enumeration.
  IF v_user.id IS NULL OR v_user.school_id IS NULL THEN
    RETURN jsonb_build_object(
      'success', true,
      'request_created', false,
      'status', 'submitted',
      'message', 'Votre demande de réinitialisation a été envoyée.'
    );
  END IF;

  -- Close prior open requests for this specific student so old approvals cannot be hijacked
  UPDATE public.password_reset_requests
  SET status = 'rejected',
      processed_at = NOW(),
      admin_notes = COALESCE(admin_notes, 'Remplacée par une nouvelle demande'),
      student_notified_at = NOW()
  WHERE status IN ('pending', 'approved')
    AND user_id = v_user.id
    AND school_id = v_user.school_id;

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
    'request_created', true,
    'request_id', v_req_id,
    'reset_token', v_token,
    'status', 'pending',
    'email', v_user.email,
    'school_id', v_user.school_id,
    'account_linked', true,
    'message', 'Votre demande de réinitialisation a été envoyée.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_password_reset_request(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_password_reset_request(TEXT) TO anon, authenticated;
