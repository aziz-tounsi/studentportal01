-- Migration 067: Student-set interactive password reset workflow
-- 1. Extend password_reset_requests with verification token, expiry, completion & acknowledgement timestamps
-- 2. Allow 'completed' status alongside 'pending', 'approved', 'rejected'
-- 3. Issue per-request token in create_password_reset_request (superseding older open requests)
-- 4. Provide anon-safe RPCs check_password_reset_status & acknowledge_password_reset_notification
-- 5. Update admin_process_password_reset_requests so approving authorizes student in-app password creation
-- 6. Enable Realtime updates on password_reset_requests

ALTER TABLE public.password_reset_requests
  ADD COLUMN IF NOT EXISTS reset_token TEXT,
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS student_notified_at TIMESTAMPTZ;

-- Replace any existing CHECK constraints referencing status so 'completed' is permitted
DO $$
DECLARE
  v_con RECORD;
BEGIN
  FOR v_con IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'password_reset_requests'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ILIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE public.password_reset_requests DROP CONSTRAINT IF EXISTS %I', v_con.conname);
  END LOOP;
END $$;

ALTER TABLE public.password_reset_requests
  ADD CONSTRAINT password_reset_requests_status_check
  CHECK (status IN ('pending', 'approved', 'rejected', 'completed'));

CREATE INDEX IF NOT EXISTS idx_password_reset_requests_email_requested
  ON public.password_reset_requests (LOWER(email), requested_at DESC);

CREATE INDEX IF NOT EXISTS idx_password_reset_requests_token
  ON public.password_reset_requests (id, reset_token);

-- Ensure password_reset_requests emits Postgres Changes events via Supabase Realtime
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
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END $$;

-- Update create_password_reset_request to generate a device proof-of-possession token
DROP FUNCTION IF EXISTS public.create_password_reset_request(TEXT);

CREATE OR REPLACE FUNCTION public.create_password_reset_request(p_email TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_identifier TEXT := LOWER(TRIM(COALESCE(p_email, '')));
  v_user       RECORD;
  v_req_id     UUID;
  v_token      TEXT;
BEGIN
  IF v_identifier = '' THEN
    RAISE EXCEPTION 'Email or matricule is required';
  END IF;

  SELECT id, email, full_name, school_id
  INTO v_user
  FROM public.users
  WHERE LOWER(email) = v_identifier
     OR LOWER(COALESCE(student_code, '')) = v_identifier
  LIMIT 1;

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

-- Anon-safe status checker scoped strictly by (request_id + reset_token)
CREATE OR REPLACE FUNCTION public.check_password_reset_status(
  p_request_id UUID,
  p_reset_token TEXT,
  p_email TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_token TEXT := TRIM(COALESCE(p_reset_token, ''));
  v_req   RECORD;
  v_status TEXT;
BEGIN
  IF p_request_id IS NULL OR v_token = '' THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  SELECT id, user_id, email, full_name, status, admin_notes,
         processed_at, completed_at, expires_at, student_notified_at
  INTO v_req
  FROM public.password_reset_requests
  WHERE id = p_request_id
    AND reset_token = v_token
    AND (
      p_email IS NULL
      OR TRIM(p_email) = ''
      OR LOWER(email) = LOWER(TRIM(p_email))
    )
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false);
  END IF;

  v_status := LOWER(COALESCE(v_req.status, 'pending'));

  IF v_status = 'approved' AND v_req.expires_at IS NOT NULL AND v_req.expires_at < NOW() THEN
    v_status := 'expired';
    UPDATE public.password_reset_requests
    SET status = 'rejected',
        admin_notes = COALESCE(admin_notes, 'Délai d''approbation expiré (72h)')
    WHERE id = v_req.id AND status = 'approved';
  END IF;

  RETURN jsonb_build_object(
    'found', true,
    'request_id', v_req.id,
    'status', v_status,
    'email', v_req.email,
    'full_name', v_req.full_name,
    'admin_notes', v_req.admin_notes,
    'processed_at', v_req.processed_at,
    'completed_at', v_req.completed_at,
    'expires_at', v_req.expires_at,
    'student_notified', v_req.student_notified_at IS NOT NULL
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_password_reset_status(UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_password_reset_status(UUID, TEXT, TEXT) TO anon, authenticated;

-- Mark a rejected/completed notification as seen on the student device
CREATE OR REPLACE FUNCTION public.acknowledge_password_reset_notification(
  p_request_id UUID,
  p_reset_token TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_token TEXT := TRIM(COALESCE(p_reset_token, ''));
  v_count INT := 0;
BEGIN
  IF p_request_id IS NULL OR v_token = '' THEN
    RETURN jsonb_build_object('success', false);
  END IF;

  UPDATE public.password_reset_requests
  SET student_notified_at = COALESCE(student_notified_at, NOW())
  WHERE id = p_request_id
    AND reset_token = v_token;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('success', v_count > 0);
END;
$$;

REVOKE ALL ON FUNCTION public.acknowledge_password_reset_notification(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.acknowledge_password_reset_notification(UUID, TEXT) TO anon, authenticated;

-- Multi-tenant admin processing RPC supporting approved -> student sets password -> completed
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

  SELECT id, role, school_id, COALESCE(is_active, true) AS is_active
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
            WHERE u.id = prr.user_id AND u.school_id = v_caller.school_id
          )
        )
      );
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'count', v_count);
  END IF;

  -- Link any previously unlinked rows if matching user belongs to caller scope
  IF v_action IN ('approved', 'completed') THEN
    UPDATE public.password_reset_requests prr
    SET user_id = u.id,
        school_id = COALESCE(prr.school_id, u.school_id),
        full_name = COALESCE(NULLIF(prr.full_name, ''), u.full_name)
    FROM public.users u
    WHERE prr.id = ANY(p_request_ids)
      AND prr.user_id IS NULL
      AND (
        LOWER(u.email) = LOWER(prr.email)
        OR LOWER(COALESCE(u.student_code, '')) = LOWER(prr.email)
      )
      AND (v_caller.role = 'super_admin' OR u.school_id = v_caller.school_id);
  END IF;

  UPDATE public.password_reset_requests prr
  SET status = v_action,
      processed_at = NOW(),
      processed_by = v_caller_id,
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
          WHERE u.id = prr.user_id AND u.school_id = v_caller.school_id
        )
      )
    );

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('success', true, 'count', v_count);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_process_password_reset_requests(UUID[], TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_process_password_reset_requests(UUID[], TEXT, TEXT) TO authenticated;
