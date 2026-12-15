-- ============================================================================
-- MIGRATION 059: FIX SUSPENSION LOCK VERIFICATION & REALTIME PROPAGATION
-- ============================================================================
-- Description:
--   1. Updates security_pre_request_guard() so lightweight status self-checks
--      (/rpc/check_user_access_status, /rpc/check_school_active_status,
--       /rpc/get_current_user_data) can execute for suspended users instead of
--      returning P0001 and triggering offline cache bypasses in mobile clients.
--      All portal data tables and mutations remain strictly blocked with PT401
--      (HTTP 401) + existing RLS policies.
--   2. Adds public.users and public.school_subscriptions to supabase_realtime
--      with REPLICA IDENTITY FULL so suspended/reactivated students lock and
--      unlock in real time while inside the app.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.security_pre_request_guard()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID;
  v_path TEXT;
  v_session_id UUID;
  v_existing_session RECORD;
BEGIN
  v_uid := auth.uid();
  IF v_uid IS NULL THEN
    RETURN;
  END IF;

  -- Allow self-status check RPCs so clients learn why access is locked
  -- (user_suspended vs school_suspended) and reflect reactivations accurately.
  v_path := lower(COALESCE(current_setting('request.path', true), ''));
  IF v_path LIKE '%/rpc/check_user_access_status%'
     OR v_path LIKE '%/rpc/check_school_active_status%'
     OR v_path LIKE '%/rpc/get_current_user_data%' THEN
    RETURN;
  END IF;

  -- 1. Check if session has been revoked or account/school is inactive
  IF NOT public.is_session_valid() THEN
    RAISE EXCEPTION '401: Unauthorized - Session has been revoked or school subscription is inactive.'
      USING ERRCODE = 'PT401';
  END IF;

  -- 2. Check session context revocation in active_session_contexts
  BEGIN
    v_session_id := (auth.jwt()->>'session_id')::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_session_id := NULL;
  END;

  IF v_session_id IS NOT NULL THEN
    SELECT * INTO v_existing_session
    FROM public.active_session_contexts
    WHERE session_id = v_session_id;

    IF FOUND AND v_existing_session.is_revoked THEN
      RAISE EXCEPTION '401: Unauthorized - Session has been terminated by an administrator.'
        USING ERRCODE = 'PT401';
    END IF;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.security_pre_request_guard() TO authenticated, anon;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'users') THEN
    EXECUTE 'ALTER TABLE public.users REPLICA IDENTITY FULL';
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'users'
    ) THEN
      EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.users';
    END IF;
  END IF;

  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'school_subscriptions') THEN
    EXECUTE 'ALTER TABLE public.school_subscriptions REPLICA IDENTITY FULL';
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'school_subscriptions'
    ) THEN
      EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.school_subscriptions';
    END IF;
  END IF;

  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'schools') THEN
    EXECUTE 'ALTER TABLE public.schools REPLICA IDENTITY FULL';
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'schools'
    ) THEN
      EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.schools';
    END IF;
  END IF;
END $$;

-- Harden toggle_user_active_status (replaces open anon grant from 055)
CREATE OR REPLACE FUNCTION public.toggle_user_active_status(p_user_ids UUID[], p_is_active BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INT;
  v_caller_school UUID;
BEGIN
  IF NOT (auth.role() = 'service_role' OR public.is_super_admin() OR public.is_school_admin()) THEN
    RAISE EXCEPTION 'Forbidden: Only administrators can toggle user active status.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  IF auth.role() = 'service_role' OR public.is_super_admin() THEN
    UPDATE public.users
    SET
      is_active = p_is_active,
      account_status = CASE WHEN p_is_active THEN 'active' ELSE 'paused_unpaid' END,
      updated_at = NOW()
    WHERE id = ANY(p_user_ids);

    GET DIAGNOSTICS v_count = ROW_COUNT;

    UPDATE public.enrollments
    SET is_active = p_is_active
    WHERE user_id = ANY(p_user_ids);
  ELSE
    v_caller_school := public.get_user_school_id();

    UPDATE public.users
    SET
      is_active = p_is_active,
      account_status = CASE WHEN p_is_active THEN 'active' ELSE 'paused_unpaid' END,
      updated_at = NOW()
    WHERE id = ANY(p_user_ids)
      AND school_id = v_caller_school;

    GET DIAGNOSTICS v_count = ROW_COUNT;

    UPDATE public.enrollments e
    SET is_active = p_is_active
    FROM public.users u
    WHERE e.user_id = u.id
      AND u.id = ANY(p_user_ids)
      AND u.school_id = v_caller_school;
  END IF;

  RETURN jsonb_build_object('success', true, 'count', v_count);
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_user_active_status(UUID[], BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.toggle_user_active_status(UUID[], BOOLEAN) TO authenticated, service_role;

-- Tighten 056 policies so schools and school_subscriptions require authenticated tenant membership
DROP POLICY IF EXISTS "Schools viewable by authenticated users" ON public.schools;
CREATE POLICY "Schools viewable by authenticated users"
ON public.schools FOR SELECT
TO authenticated
USING (
  id = public.get_user_school_id()
  OR public.is_super_admin()
);

DROP POLICY IF EXISTS "Subscriptions viewable by authenticated users" ON public.school_subscriptions;
CREATE POLICY "Subscriptions viewable by authenticated users"
ON public.school_subscriptions FOR SELECT
TO authenticated
USING (
  school_id = public.get_user_school_id()
  OR public.is_super_admin()
);

