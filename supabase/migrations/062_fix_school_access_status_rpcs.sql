-- ==============================================================================
-- Migration 062: Fix check_school_active_status & check_user_access_status RPCs
-- ==============================================================================
-- Migration 056 referenced a non-existent `schools.status` column, causing both
-- RPCs to fail with SQLSTATE 42703 ("column status does not exist") at runtime.
-- This restores authoritative, crash-free suspension checks against
-- public.schools.is_active and public.school_subscriptions.status.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.check_school_active_status(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_school RECORD;
  v_sub RECORD;
  v_is_suspended BOOLEAN := false;
  v_reason TEXT := NULL;
  v_sub_status TEXT := NULL;
BEGIN
  IF p_school_id IS NULL THEN
    RETURN jsonb_build_object(
      'exists', false,
      'is_suspended', false,
      'is_active', true
    );
  END IF;

  SELECT id, is_active
  INTO v_school
  FROM public.schools
  WHERE id = p_school_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'exists', false,
      'is_suspended', true,
      'is_active', false,
      'reason', 'school_not_found'
    );
  END IF;

  IF COALESCE(v_school.is_active, true) = false THEN
    v_is_suspended := true;
    v_reason := 'school_inactive';
  END IF;

  SELECT status::TEXT AS status
  INTO v_sub
  FROM public.school_subscriptions
  WHERE school_id = p_school_id
  ORDER BY created_at DESC
  LIMIT 1;

  IF FOUND THEN
    v_sub_status := v_sub.status;
    IF v_sub_status IN ('suspended', 'cancelled') THEN
      v_is_suspended := true;
      v_reason := 'subscription_suspended';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'exists', true,
    'school_id', v_school.id,
    'is_active', CASE WHEN v_is_suspended THEN false ELSE COALESCE(v_school.is_active, true) END,
    'sub_status', v_sub_status,
    'is_suspended', v_is_suspended,
    'reason', v_reason
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.check_school_active_status(UUID) TO authenticated, anon, service_role;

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

  -- Super admin is never locked out by school/tenant switches
  IF v_user.role = 'super_admin' THEN
    RETURN jsonb_build_object(
      'authenticated', true,
      'user_id', v_user.id,
      'school_id', v_user.school_id,
      'role', v_user.role,
      'is_locked', false,
      'user_is_active', true,
      'user_account_status', 'active',
      'reason', NULL
    );
  END IF;

  -- 1. Check user status (for students account_status/is_active; for admins is_active)
  IF COALESCE(v_user.is_active, true) = false
     OR (v_user.role = 'student' AND v_user.account_status IN ('paused_unpaid', 'suspended')) THEN
    v_is_locked := true;
    v_reason := 'user_suspended';
  END IF;

  -- 2. Check school status (applies to ALL non-super_admin roles including owner/admin/staff/student)
  IF v_user.school_id IS NOT NULL THEN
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
