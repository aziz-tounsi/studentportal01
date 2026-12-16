-- ==============================================================================
-- Migration 063: Enforce School Suspension on School Admin Surface for All Roles
-- ==============================================================================
-- Accounts such as admin@isgc.dz hold role = 'super_admin' while bound to a
-- tenant school_id (e.g. Fajer El Bayen School). When operating Platform Console
-- (x-app-surface = 'platform_console'), super_admin must bypass school suspension
-- in order to manage and reactivate schools. However, when logged into a school's
-- Admin Dashboard (x-app-surface = 'school_admin') or Student App
-- (x-app-surface = 'student_mobile'), school suspension MUST lock that surface.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.is_session_valid()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID;
  v_session_id UUID;
  v_jwt JSONB;
  v_user RECORD;
  v_session RECORD;
  v_surface TEXT := '';
BEGIN
  v_uid := auth.uid();
  IF v_uid IS NULL THEN
    RETURN TRUE;
  END IF;

  BEGIN
    v_jwt := auth.jwt();
    v_session_id := (v_jwt->>'session_id')::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_session_id := NULL;
  END;

  IF v_session_id IS NOT NULL THEN
    SELECT * INTO v_session
    FROM public.active_session_contexts
    WHERE session_id = v_session_id;

    IF FOUND AND v_session.is_revoked = TRUE THEN
      RETURN FALSE;
    END IF;
  END IF;

  SELECT id, role::TEXT AS role, school_id, is_active, COALESCE(account_status, 'active') AS account_status
  INTO v_user
  FROM public.users
  WHERE id = v_uid
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  IF COALESCE(v_user.is_active, TRUE) = FALSE THEN
    RETURN FALSE;
  END IF;

  BEGIN
    v_surface := lower(COALESCE((NULLIF(current_setting('request.headers', true), '')::jsonb)->>'x-app-surface', ''));
  EXCEPTION WHEN OTHERS THEN
    v_surface := '';
  END;

  -- Super admin bypasses tenant suspension ONLY outside school_admin / student_mobile surfaces
  IF v_user.role = 'super_admin' AND v_surface NOT IN ('school_admin', 'student_mobile') THEN
    RETURN TRUE;
  END IF;

  IF v_user.role = 'student' AND v_user.account_status != 'active' THEN
    RETURN FALSE;
  END IF;

  IF v_user.school_id IS NOT NULL THEN
    IF NOT public.is_school_subscription_active(v_user.school_id) THEN
      RETURN FALSE;
    END IF;
  END IF;

  RETURN TRUE;
END;
$$;

GRANT EXECUTE ON FUNCTION public.is_session_valid() TO authenticated, anon, service_role;

CREATE OR REPLACE FUNCTION public.check_user_access_status()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user RECORD;
  v_school RECORD;
  v_sub RECORD;
  v_is_locked BOOLEAN := false;
  v_reason TEXT := NULL;
  v_sub_status TEXT := NULL;
  v_surface TEXT := '';
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object(
      'authenticated', false,
      'is_locked', false,
      'reason', NULL
    );
  END IF;

  SELECT id, school_id, is_active, COALESCE(account_status, 'active') AS account_status, role::TEXT AS role
  INTO v_user
  FROM public.users
  WHERE id = auth.uid();

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'authenticated', false,
      'is_locked', true,
      'reason', 'user_not_found'
    );
  END IF;

  IF COALESCE(v_user.is_active, true) = false
     OR (v_user.role = 'student' AND v_user.account_status IN ('paused_unpaid', 'suspended')) THEN
    v_is_locked := true;
    v_reason := 'user_suspended';
  END IF;

  BEGIN
    v_surface := lower(COALESCE((NULLIF(current_setting('request.headers', true), '')::jsonb)->>'x-app-surface', ''));
  EXCEPTION WHEN OTHERS THEN
    v_surface := '';
  END;

  -- Super admin bypasses school suspension ONLY when not operating a school/student surface
  IF v_user.role = 'super_admin' AND v_surface NOT IN ('school_admin', 'student_mobile') THEN
    RETURN jsonb_build_object(
      'authenticated', true,
      'user_id', v_user.id,
      'school_id', v_user.school_id,
      'role', v_user.role,
      'is_locked', v_is_locked,
      'user_is_active', COALESCE(v_user.is_active, true),
      'user_account_status', v_user.account_status,
      'reason', v_reason
    );
  END IF;

  IF NOT v_is_locked AND v_user.school_id IS NOT NULL THEN
    SELECT id, is_active
    INTO v_school
    FROM public.schools
    WHERE id = v_user.school_id;

    IF NOT FOUND OR COALESCE(v_school.is_active, true) = false THEN
      v_is_locked := true;
      v_reason := 'school_suspended';
    END IF;

    SELECT status::TEXT AS status
    INTO v_sub
    FROM public.school_subscriptions
    WHERE school_id = v_user.school_id
    ORDER BY created_at DESC
    LIMIT 1;

    IF FOUND THEN
      v_sub_status := v_sub.status;
      IF v_sub_status IN ('suspended', 'cancelled') THEN
        v_is_locked := true;
        v_reason := 'school_suspended';
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'authenticated', true,
    'user_id', v_user.id,
    'school_id', v_user.school_id,
    'role', v_user.role,
    'is_locked', v_is_locked,
    'user_is_active', COALESCE(v_user.is_active, true),
    'user_account_status', v_user.account_status,
    'sub_status', v_sub_status,
    'reason', v_reason
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.check_user_access_status() TO authenticated, anon, service_role;
