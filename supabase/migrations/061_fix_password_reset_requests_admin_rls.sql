-- ==============================================================================
-- Migration 061: Fix Password Reset Requests RLS Policies & Admin Processing RPC
-- ==============================================================================
-- Fixes silent 0-row PostgREST updates/deletes when school admins/owners/staff
-- approve, reject, or delete password_reset_requests rows.
-- ==============================================================================

-- 1. Ensure school_id is backfilled from users where missing (idempotent)
UPDATE public.password_reset_requests prr
SET school_id = u.school_id
FROM public.users u
WHERE prr.school_id IS NULL
  AND (
    prr.user_id = u.id
    OR (prr.email IS NOT NULL AND LOWER(prr.email) = LOWER(u.email))
  )
  AND u.school_id IS NOT NULL;

-- 2. Enable RLS and replace all legacy/stale policies on password_reset_requests
ALTER TABLE public.password_reset_requests ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE
  pol RECORD;
BEGIN
  FOR pol IN
    SELECT policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'password_reset_requests'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.password_reset_requests', pol.policyname);
  END LOOP;
END $$;

CREATE POLICY "password_reset_requests_select_tenant"
  ON public.password_reset_requests
  FOR SELECT
  TO authenticated
  USING (
    public.is_super_admin()
    OR (
      public.is_school_admin()
      AND (
        school_id = public.get_user_school_id()
        OR EXISTS (
          SELECT 1
          FROM public.users u
          WHERE (
            u.id = password_reset_requests.user_id
            OR (password_reset_requests.email IS NOT NULL AND LOWER(u.email) = LOWER(password_reset_requests.email))
          )
          AND u.school_id = public.get_user_school_id()
        )
      )
    )
  );

CREATE POLICY "password_reset_requests_insert_tenant"
  ON public.password_reset_requests
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_super_admin()
    OR (
      public.is_school_admin()
      AND (school_id IS NULL OR school_id = public.get_user_school_id())
    )
  );

CREATE POLICY "password_reset_requests_update_tenant"
  ON public.password_reset_requests
  FOR UPDATE
  TO authenticated
  USING (
    public.is_super_admin()
    OR (
      public.is_school_admin()
      AND (
        school_id = public.get_user_school_id()
        OR EXISTS (
          SELECT 1
          FROM public.users u
          WHERE (
            u.id = password_reset_requests.user_id
            OR (password_reset_requests.email IS NOT NULL AND LOWER(u.email) = LOWER(password_reset_requests.email))
          )
          AND u.school_id = public.get_user_school_id()
        )
      )
    )
  )
  WITH CHECK (
    public.is_super_admin()
    OR (
      public.is_school_admin()
      AND (
        school_id IS NULL
        OR school_id = public.get_user_school_id()
        OR EXISTS (
          SELECT 1
          FROM public.users u
          WHERE (
            u.id = password_reset_requests.user_id
            OR (password_reset_requests.email IS NOT NULL AND LOWER(u.email) = LOWER(password_reset_requests.email))
          )
          AND u.school_id = public.get_user_school_id()
        )
      )
    )
  );

CREATE POLICY "password_reset_requests_delete_tenant"
  ON public.password_reset_requests
  FOR DELETE
  TO authenticated
  USING (
    public.is_super_admin()
    OR (
      public.is_school_admin()
      AND (
        school_id = public.get_user_school_id()
        OR EXISTS (
          SELECT 1
          FROM public.users u
          WHERE (
            u.id = password_reset_requests.user_id
            OR (password_reset_requests.email IS NOT NULL AND LOWER(u.email) = LOWER(password_reset_requests.email))
          )
          AND u.school_id = public.get_user_school_id()
        )
      )
    )
  );

-- 3. Authoritative tenant-isolated admin RPC for batch/single approve, reject, delete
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
  v_is_super BOOLEAN;
  v_school_id UUID;
  v_action TEXT := LOWER(TRIM(COALESCE(p_action, '')));
  v_count INT := 0;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF NOT public.is_school_admin() THEN
    RAISE EXCEPTION 'Forbidden: school administrator role required';
  END IF;

  IF v_action NOT IN ('approved', 'rejected', 'delete') THEN
    RAISE EXCEPTION 'Invalid action: %', p_action;
  END IF;

  IF p_request_ids IS NULL OR array_length(p_request_ids, 1) IS NULL THEN
    RETURN jsonb_build_object('success', false, 'count', 0);
  END IF;

  v_is_super := public.is_super_admin();
  v_school_id := public.get_user_school_id();

  IF v_action = 'delete' THEN
    DELETE FROM public.password_reset_requests prr
    WHERE prr.id = ANY(p_request_ids)
      AND (
        v_is_super
        OR (
          v_school_id IS NOT NULL
          AND (
            prr.school_id = v_school_id
            OR EXISTS (
              SELECT 1
              FROM public.users u
              WHERE (
                u.id = prr.user_id
                OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
              )
              AND u.school_id = v_school_id
            )
          )
        )
      );
    GET DIAGNOSTICS v_count = ROW_COUNT;
  ELSE
    UPDATE public.password_reset_requests prr
    SET
      status = v_action,
      processed_at = NOW(),
      processed_by = v_caller_id,
      new_password_sent = CASE
        WHEN v_action = 'approved' THEN true
        ELSE prr.new_password_sent
      END,
      admin_notes = COALESCE(NULLIF(TRIM(COALESCE(p_admin_notes, '')), ''), prr.admin_notes),
      school_id = COALESCE(prr.school_id, v_school_id)
    WHERE prr.id = ANY(p_request_ids)
      AND (
        v_is_super
        OR (
          v_school_id IS NOT NULL
          AND (
            prr.school_id = v_school_id
            OR EXISTS (
              SELECT 1
              FROM public.users u
              WHERE (
                u.id = prr.user_id
                OR (prr.email IS NOT NULL AND LOWER(u.email) = LOWER(prr.email))
              )
              AND u.school_id = v_school_id
            )
          )
        )
      );
    GET DIAGNOSTICS v_count = ROW_COUNT;
  END IF;

  RETURN jsonb_build_object('success', v_count > 0, 'count', v_count);
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_process_password_reset_requests(UUID[], TEXT, TEXT) TO authenticated, service_role;
