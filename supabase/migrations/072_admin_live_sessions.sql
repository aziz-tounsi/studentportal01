-- ==============================================================================
-- Migration 072: Admin Dashboard Live Sessions, Desktop Tracking & Force Logout
-- ==============================================================================
-- Tracks every login into Admin Dashboard per school and per device with:
--   - Exact Windows desktop name (from Talim Desktop WebView2 host) / browser info
--   - Login timestamp, live activity heartbeat, and exact inactivity timestamp
--   - Real-time instant remote logout (per device or per school)
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.admin_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    auth_session_id UUID,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    user_email TEXT NOT NULL DEFAULT '',
    user_full_name TEXT NOT NULL DEFAULT '',
    user_role TEXT NOT NULL DEFAULT 'admin',
    school_name TEXT,
    desktop_name TEXT NOT NULL DEFAULT '',
    windows_user TEXT,
    device_label TEXT NOT NULL DEFAULT '',
    app_mode TEXT NOT NULL DEFAULT 'web' CHECK (app_mode IN ('desktop_app', 'pwa', 'web')),
    app_surface TEXT NOT NULL DEFAULT 'school_admin',
    os_name TEXT,
    browser_name TEXT,
    device_fingerprint TEXT,
    ip_address TEXT,
    user_agent TEXT,
    status TEXT NOT NULL DEFAULT 'active'
        CHECK (status IN ('active', 'idle', 'inactive', 'logged_out', 'revoked', 'expired')),
    is_revoked BOOLEAN NOT NULL DEFAULT FALSE,
    logged_in_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_activity_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    inactive_at TIMESTAMPTZ,
    logged_out_at TIMESTAMPTZ,
    revoked_at TIMESTAMPTZ,
    revoked_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    revoked_by_name TEXT,
    revocation_reason TEXT
);

CREATE INDEX IF NOT EXISTS idx_admin_sessions_school_logged_in
    ON public.admin_sessions(school_id, logged_in_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_sessions_user_logged_in
    ON public.admin_sessions(user_id, logged_in_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_sessions_status_last_seen
    ON public.admin_sessions(status, last_seen_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_sessions_auth_session
    ON public.admin_sessions(auth_session_id);

ALTER TABLE public.admin_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.admin_sessions REPLICA IDENTITY FULL;

DROP POLICY IF EXISTS "Admin sessions tenant select" ON public.admin_sessions;
CREATE POLICY "Admin sessions tenant select"
ON public.admin_sessions FOR SELECT
TO authenticated
USING (
    public.is_super_admin()
    OR user_id = auth.uid()
    OR (
        (public.is_school_admin() OR public.get_user_role() = 'manager')
        AND school_id = public.get_user_school_id()
    )
);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'admin_sessions'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.admin_sessions;
    END IF;
END $$;

-- Helper: Extract caller client IP from PostgREST request headers safely
CREATE OR REPLACE FUNCTION public._resolve_request_client_ip()
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_headers JSONB;
    v_raw TEXT;
BEGIN
    BEGIN
        v_headers := NULLIF(current_setting('request.headers', true), '')::jsonb;
    EXCEPTION WHEN OTHERS THEN
        RETURN NULL;
    END;

    IF v_headers IS NULL THEN
        RETURN NULL;
    END IF;

    v_raw := COALESCE(
        NULLIF(trim(v_headers->>'cf-connecting-ip'), ''),
        NULLIF(trim(v_headers->>'x-real-ip'), ''),
        NULLIF(trim(split_part(COALESCE(v_headers->>'x-forwarded-for', ''), ',', 1)), '')
    );
    RETURN v_raw;
END;
$$;

-- Helper: Mark any active/idle sessions whose heartbeats stopped > 90s ago as inactive
CREATE OR REPLACE FUNCTION public._sweep_stale_admin_sessions(
    p_school_id UUID DEFAULT NULL,
    p_user_id UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.admin_sessions
    SET
        status = 'inactive',
        inactive_at = COALESCE(inactive_at, last_seen_at)
    WHERE status IN ('active', 'idle')
      AND is_revoked = FALSE
      AND last_seen_at < NOW() - INTERVAL '90 seconds'
      AND (p_school_id IS NULL OR school_id = p_school_id)
      AND (p_user_id IS NULL OR user_id = p_user_id);
END;
$$;

-- RPC 1: Register or resume a live Admin Dashboard login session
CREATE OR REPLACE FUNCTION public.register_admin_session(
    p_session_id UUID DEFAULT NULL,
    p_desktop_name TEXT DEFAULT NULL,
    p_windows_user TEXT DEFAULT NULL,
    p_device_label TEXT DEFAULT NULL,
    p_app_mode TEXT DEFAULT 'web',
    p_app_surface TEXT DEFAULT 'school_admin',
    p_os_name TEXT DEFAULT NULL,
    p_browser_name TEXT DEFAULT NULL,
    p_device_fingerprint TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_user RECORD;
    v_school_name TEXT;
    v_headers JSONB;
    v_auth_session_id UUID;
    v_existing RECORD;
    v_ctx RECORD;
    v_session_id UUID := COALESCE(p_session_id, gen_random_uuid());
    v_ip TEXT;
    v_ua TEXT;
    v_fp TEXT;
    v_mode TEXT;
    v_desktop TEXT;
    v_label TEXT;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not authenticated');
    END IF;

    SELECT id, school_id, email, full_name, role::TEXT AS role, is_active
    INTO v_user
    FROM public.users
    WHERE id = v_uid
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'User profile not found');
    END IF;

    IF v_user.role NOT IN ('super_admin', 'owner', 'admin', 'staff', 'manager') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Admin role required');
    END IF;

    IF v_user.school_id IS NOT NULL THEN
        SELECT name INTO v_school_name
        FROM public.schools
        WHERE id = v_user.school_id
        LIMIT 1;
    END IF;

    BEGIN
        v_headers := NULLIF(current_setting('request.headers', true), '')::jsonb;
    EXCEPTION WHEN OTHERS THEN
        v_headers := '{}'::jsonb;
    END;

    BEGIN
        v_auth_session_id := (auth.jwt()->>'session_id')::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_auth_session_id := NULL;
    END;

    IF v_auth_session_id IS NOT NULL THEN
        SELECT is_revoked, revocation_reason
        INTO v_ctx
        FROM public.active_session_contexts
        WHERE session_id = v_auth_session_id
        LIMIT 1;

        IF FOUND AND v_ctx.is_revoked = TRUE THEN
            RETURN jsonb_build_object(
                'success', false,
                'is_revoked', true,
                'status', 'revoked',
                'reason', COALESCE(v_ctx.revocation_reason, 'Votre session a été déconnectée à distance par un administrateur.')
            );
        END IF;
    END IF;

    -- Inspect existing row if client supplied an id (e.g. reload)
    SELECT * INTO v_existing
    FROM public.admin_sessions
    WHERE id = v_session_id
    LIMIT 1;

    IF FOUND THEN
        IF v_existing.user_id <> v_uid THEN
            v_session_id := gen_random_uuid();
        ELSIF v_existing.is_revoked = TRUE OR v_existing.status = 'revoked' THEN
            RETURN jsonb_build_object(
                'success', false,
                'is_revoked', true,
                'status', 'revoked',
                'session_id', v_session_id,
                'reason', COALESCE(v_existing.revocation_reason, 'Votre session sur cet appareil a été déconnectée à distance par un administrateur.')
            );
        ELSIF v_existing.status IN ('logged_out', 'expired') THEN
            -- Start a brand new historical record on a fresh login
            v_session_id := gen_random_uuid();
        END IF;
    END IF;

    PERFORM public._sweep_stale_admin_sessions(v_user.school_id, v_uid);

    v_ip := public._resolve_request_client_ip();
    v_ua := NULLIF(trim(COALESCE(v_headers->>'user-agent', '')), '');
    v_fp := COALESCE(
        NULLIF(trim(p_device_fingerprint), ''),
        NULLIF(trim(COALESCE(v_headers->>'x-device-fingerprint', '')), '')
    );
    v_mode := CASE
        WHEN lower(COALESCE(p_app_mode, '')) IN ('desktop_app', 'pwa', 'web')
            THEN lower(p_app_mode)
        ELSE 'web'
    END;
    v_desktop := COALESCE(NULLIF(trim(p_desktop_name), ''), NULLIF(trim(p_device_label), ''), 'Poste Web');
    v_label := COALESCE(NULLIF(trim(p_device_label), ''), v_desktop);

    INSERT INTO public.admin_sessions (
        id, auth_session_id, user_id, school_id,
        user_email, user_full_name, user_role, school_name,
        desktop_name, windows_user, device_label, app_mode, app_surface,
        os_name, browser_name, device_fingerprint, ip_address, user_agent,
        status, is_revoked, logged_in_at, last_seen_at, last_activity_at, inactive_at
    ) VALUES (
        v_session_id, v_auth_session_id, v_uid, v_user.school_id,
        COALESCE(v_user.email, ''), COALESCE(v_user.full_name, ''), COALESCE(v_user.role, 'admin'), v_school_name,
        v_desktop, NULLIF(trim(p_windows_user), ''), v_label, v_mode, COALESCE(NULLIF(trim(p_app_surface), ''), 'school_admin'),
        NULLIF(trim(p_os_name), ''), NULLIF(trim(p_browser_name), ''), v_fp, v_ip, v_ua,
        'active', FALSE, NOW(), NOW(), NOW(), NULL
    )
    ON CONFLICT (id) DO UPDATE SET
        auth_session_id = COALESCE(EXCLUDED.auth_session_id, public.admin_sessions.auth_session_id),
        user_email = EXCLUDED.user_email,
        user_full_name = EXCLUDED.user_full_name,
        user_role = EXCLUDED.user_role,
        school_name = COALESCE(EXCLUDED.school_name, public.admin_sessions.school_name),
        desktop_name = CASE WHEN EXCLUDED.desktop_name <> '' THEN EXCLUDED.desktop_name ELSE public.admin_sessions.desktop_name END,
        windows_user = COALESCE(EXCLUDED.windows_user, public.admin_sessions.windows_user),
        device_label = CASE WHEN EXCLUDED.device_label <> '' THEN EXCLUDED.device_label ELSE public.admin_sessions.device_label END,
        app_mode = EXCLUDED.app_mode,
        os_name = COALESCE(EXCLUDED.os_name, public.admin_sessions.os_name),
        browser_name = COALESCE(EXCLUDED.browser_name, public.admin_sessions.browser_name),
        device_fingerprint = COALESCE(EXCLUDED.device_fingerprint, public.admin_sessions.device_fingerprint),
        ip_address = COALESCE(EXCLUDED.ip_address, public.admin_sessions.ip_address),
        user_agent = COALESCE(EXCLUDED.user_agent, public.admin_sessions.user_agent),
        status = 'active',
        last_seen_at = NOW(),
        last_activity_at = NOW(),
        inactive_at = NULL
    WHERE public.admin_sessions.user_id = v_uid
      AND public.admin_sessions.is_revoked = FALSE;

    -- Keep active_session_contexts in sync without overwriting revocation
    IF v_auth_session_id IS NOT NULL THEN
        INSERT INTO public.active_session_contexts (
            session_id, user_id, school_id, initial_ip, last_ip,
            initial_fingerprint, last_fingerprint, app_surface, user_agent,
            created_at, last_seen_at
        ) VALUES (
            v_auth_session_id, v_uid, v_user.school_id, v_ip, v_ip,
            v_fp, v_fp, COALESCE(NULLIF(trim(p_app_surface), ''), 'school_admin'), v_ua,
            NOW(), NOW()
        )
        ON CONFLICT (session_id) DO UPDATE SET
            last_ip = COALESCE(EXCLUDED.last_ip, public.active_session_contexts.last_ip),
            last_fingerprint = COALESCE(EXCLUDED.last_fingerprint, public.active_session_contexts.last_fingerprint),
            user_agent = COALESCE(EXCLUDED.user_agent, public.active_session_contexts.user_agent),
            last_seen_at = NOW(),
            request_count = public.active_session_contexts.request_count + 1
        WHERE public.active_session_contexts.is_revoked = FALSE;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'is_revoked', false,
        'session_id', v_session_id,
        'status', 'active',
        'desktop_name', v_desktop,
        'school_id', v_user.school_id,
        'server_now', NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.register_admin_session(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_admin_session(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

-- RPC 2: Heartbeat & live activity / idle tracking
CREATE OR REPLACE FUNCTION public.heartbeat_admin_session(
    p_session_id UUID,
    p_is_idle BOOLEAN DEFAULT FALSE,
    p_desktop_name TEXT DEFAULT NULL,
    p_windows_user TEXT DEFAULT NULL,
    p_device_label TEXT DEFAULT NULL,
    p_app_mode TEXT DEFAULT NULL,
    p_os_name TEXT DEFAULT NULL,
    p_browser_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_row RECORD;
    v_auth_session_id UUID;
    v_ctx RECORD;
    v_new_status TEXT;
    v_ip TEXT;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL OR p_session_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'is_revoked', false, 'error', 'Invalid session');
    END IF;

    BEGIN
        v_auth_session_id := (auth.jwt()->>'session_id')::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_auth_session_id := NULL;
    END;

    IF v_auth_session_id IS NOT NULL THEN
        SELECT is_revoked, revocation_reason INTO v_ctx
        FROM public.active_session_contexts
        WHERE session_id = v_auth_session_id
        LIMIT 1;
        IF FOUND AND v_ctx.is_revoked = TRUE THEN
            RETURN jsonb_build_object(
                'success', false,
                'is_revoked', true,
                'status', 'revoked',
                'reason', COALESCE(v_ctx.revocation_reason, 'Votre session a été déconnectée à distance par un administrateur.')
            );
        END IF;
    END IF;

    SELECT * INTO v_row
    FROM public.admin_sessions
    WHERE id = p_session_id AND user_id = v_uid
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'is_revoked', false, 'status', 'missing');
    END IF;

    IF v_row.is_revoked = TRUE OR v_row.status = 'revoked' THEN
        RETURN jsonb_build_object(
            'success', false,
            'is_revoked', true,
            'status', 'revoked',
            'reason', COALESCE(v_row.revocation_reason, 'Votre session sur cet appareil a été déconnectée à distance par un administrateur.')
        );
    END IF;

    IF v_row.status IN ('logged_out', 'expired') THEN
        RETURN jsonb_build_object('success', false, 'is_revoked', false, 'status', v_row.status);
    END IF;

    v_new_status := CASE WHEN COALESCE(p_is_idle, FALSE) THEN 'idle' ELSE 'active' END;
    v_ip := public._resolve_request_client_ip();

    UPDATE public.admin_sessions
    SET
        status = v_new_status,
        last_seen_at = NOW(),
        last_activity_at = CASE WHEN v_new_status = 'active' THEN NOW() ELSE last_activity_at END,
        inactive_at = CASE
            WHEN v_new_status = 'idle' THEN COALESCE(inactive_at, NOW())
            ELSE NULL
        END,
        ip_address = COALESCE(v_ip, ip_address),
        desktop_name = COALESCE(NULLIF(trim(p_desktop_name), ''), desktop_name),
        windows_user = COALESCE(NULLIF(trim(p_windows_user), ''), windows_user),
        device_label = COALESCE(NULLIF(trim(p_device_label), ''), device_label),
        app_mode = COALESCE(NULLIF(trim(p_app_mode), ''), app_mode),
        os_name = COALESCE(NULLIF(trim(p_os_name), ''), os_name),
        browser_name = COALESCE(NULLIF(trim(p_browser_name), ''), browser_name)
    WHERE id = p_session_id AND user_id = v_uid AND is_revoked = FALSE;

    IF v_row.school_id IS NOT NULL THEN
        PERFORM public._sweep_stale_admin_sessions(v_row.school_id, NULL);
    END IF;

    IF v_auth_session_id IS NOT NULL THEN
        UPDATE public.active_session_contexts
        SET
            last_seen_at = NOW(),
            last_ip = COALESCE(v_ip, last_ip),
            request_count = request_count + 1
        WHERE session_id = v_auth_session_id AND is_revoked = FALSE;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'is_revoked', false,
        'status', v_new_status,
        'server_now', NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.heartbeat_admin_session(UUID, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.heartbeat_admin_session(UUID, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

-- RPC 3: Mark session idle/inactive cleanly on tab hide or window close
CREATE OR REPLACE FUNCTION public.mark_admin_session_inactive(
    p_session_id UUID,
    p_reason TEXT DEFAULT 'tab_hidden'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_status TEXT;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL OR p_session_id IS NULL THEN
        RETURN jsonb_build_object('success', false);
    END IF;

    v_status := CASE WHEN p_reason = 'window_closed' THEN 'inactive' ELSE 'idle' END;

    UPDATE public.admin_sessions
    SET
        status = v_status,
        inactive_at = COALESCE(inactive_at, NOW()),
        last_seen_at = NOW()
    WHERE id = p_session_id
      AND user_id = v_uid
      AND is_revoked = FALSE
      AND status NOT IN ('logged_out', 'revoked', 'expired');

    RETURN jsonb_build_object('success', true, 'status', v_status);
END;
$$;

REVOKE ALL ON FUNCTION public.mark_admin_session_inactive(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_admin_session_inactive(UUID, TEXT) TO authenticated, service_role;

-- RPC 4: Clean user-initiated logout
CREATE OR REPLACE FUNCTION public.end_admin_session(
    p_session_id UUID,
    p_reason TEXT DEFAULT 'user_logout'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL OR p_session_id IS NULL THEN
        RETURN jsonb_build_object('success', false);
    END IF;

    UPDATE public.admin_sessions
    SET
        status = 'logged_out',
        logged_out_at = NOW(),
        inactive_at = COALESCE(inactive_at, NOW()),
        last_seen_at = NOW()
    WHERE id = p_session_id
      AND user_id = v_uid
      AND is_revoked = FALSE;

    RETURN jsonb_build_object('success', true);
END;
$$;

REVOKE ALL ON FUNCTION public.end_admin_session(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.end_admin_session(UUID, TEXT) TO authenticated, service_role;

-- RPC 5: Instant remote logout / session revocation (single device OR entire school)
CREATE OR REPLACE FUNCTION public.revoke_admin_session(
    p_session_id UUID DEFAULT NULL,
    p_school_id UUID DEFAULT NULL,
    p_exclude_session_id UUID DEFAULT NULL,
    p_reason TEXT DEFAULT 'Déconnecté à distance par un administrateur'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_caller RECORD;
    v_is_super BOOLEAN;
    v_reason TEXT := COALESCE(NULLIF(trim(p_reason), ''), 'Déconnecté à distance par un administrateur');
    v_revoked_rows JSONB := '[]'::jsonb;
    v_count INT := 0;
    v_auth_ids UUID[];
    v_rec RECORD;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '401: Non authentifié' USING ERRCODE = '42501';
    END IF;

    SELECT id, school_id, full_name, email, role::TEXT AS role
    INTO v_caller
    FROM public.users
    WHERE id = v_uid
    LIMIT 1;

    v_is_super := public.is_super_admin() OR v_caller.role = 'super_admin';

    IF NOT v_is_super AND v_caller.role NOT IN ('owner', 'admin', 'manager', 'staff') THEN
        RAISE EXCEPTION '403: Privilèges administrateur requis' USING ERRCODE = '42501';
    END IF;

    IF p_session_id IS NULL AND p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'p_session_id ou p_school_id requis');
    END IF;

    WITH updated AS (
        UPDATE public.admin_sessions s
        SET
            status = 'revoked',
            is_revoked = TRUE,
            revoked_at = NOW(),
            revoked_by = v_uid,
            revoked_by_name = COALESCE(NULLIF(trim(v_caller.full_name), ''), v_caller.email, 'Administrateur'),
            revocation_reason = v_reason,
            inactive_at = COALESCE(s.inactive_at, NOW())
        WHERE s.is_revoked = FALSE
          AND s.status NOT IN ('logged_out', 'revoked', 'expired')
          AND (p_session_id IS NULL OR s.id = p_session_id)
          AND (p_school_id IS NULL OR s.school_id = p_school_id)
          AND (p_exclude_session_id IS NULL OR s.id <> p_exclude_session_id)
          AND (
              v_is_super
              OR (
                  s.school_id = v_caller.school_id
                  AND (v_caller.role IN ('owner', 'admin', 'manager') OR s.user_id = v_uid)
              )
          )
        RETURNING s.id, s.auth_session_id, s.user_id, s.school_id, s.desktop_name
    )
    SELECT
        COUNT(*)::INT,
        COALESCE(ARRAY_AGG(auth_session_id) FILTER (WHERE auth_session_id IS NOT NULL), ARRAY[]::UUID[]),
        COALESCE(jsonb_agg(to_jsonb(updated)), '[]'::jsonb)
    INTO v_count, v_auth_ids, v_revoked_rows
    FROM updated;

    -- Revoke matching auth_session_id in active_session_contexts ONLY if no live non-revoked
    -- sibling tab/app session shares that same GoTrue auth_session_id
    IF v_auth_ids IS NOT NULL AND array_length(v_auth_ids, 1) > 0 THEN
        UPDATE public.active_session_contexts ctx
        SET
            is_revoked = TRUE,
            revoked_at = NOW(),
            revocation_reason = v_reason,
            risk_score = 100
        WHERE ctx.session_id = ANY(v_auth_ids)
          AND NOT EXISTS (
              SELECT 1
              FROM public.admin_sessions live_s
              WHERE live_s.auth_session_id = ctx.session_id
                AND live_s.is_revoked = FALSE
                AND live_s.status IN ('active', 'idle')
          );
    END IF;

    -- Record administrative security audit event per revoked session
    FOR v_rec IN SELECT * FROM jsonb_to_recordset(v_revoked_rows) AS x(id UUID, user_id UUID, school_id UUID, desktop_name TEXT)
    LOOP
        INSERT INTO public.security_events (
            user_id, school_id, session_id, event_type, severity,
            app_surface, details, resolved, resolved_at, resolved_by
        ) VALUES (
            v_rec.user_id,
            v_rec.school_id,
            v_rec.id,
            'admin_session_killed',
            'high',
            CASE WHEN v_is_super THEN 'console_admin' ELSE 'school_admin' END,
            jsonb_build_object(
                'reason', v_reason,
                'desktop_name', v_rec.desktop_name,
                'revoked_by', v_uid
            ),
            TRUE, NOW(), v_uid
        );
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'revoked_count', v_count,
        'server_now', NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_admin_session(UUID, UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_admin_session(UUID, UUID, UUID, TEXT) TO authenticated, service_role;

-- RPC 6: Fetch school-scoped or multi-school live sessions + login/inactivity history
CREATE OR REPLACE FUNCTION public.get_admin_sessions_snapshot(
    p_school_id UUID DEFAULT NULL,
    p_limit INT DEFAULT 250
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_caller RECORD;
    v_is_super BOOLEAN;
    v_effective_school UUID;
    v_sessions JSONB;
    v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 250), 1), 1000);
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '401: Non authentifié' USING ERRCODE = '42501';
    END IF;

    SELECT id, school_id, role::TEXT AS role
    INTO v_caller
    FROM public.users
    WHERE id = v_uid
    LIMIT 1;

    v_is_super := public.is_super_admin() OR v_caller.role = 'super_admin';

    IF NOT v_is_super AND v_caller.role NOT IN ('owner', 'admin', 'manager', 'staff') THEN
        RAISE EXCEPTION '403: Accès refusé' USING ERRCODE = '42501';
    END IF;

    v_effective_school := CASE
        WHEN v_is_super THEN p_school_id
        ELSE v_caller.school_id
    END;

    PERFORM public._sweep_stale_admin_sessions(v_effective_school, NULL);

    SELECT COALESCE(jsonb_agg(row_data ORDER BY sort_live DESC, sort_time DESC), '[]'::jsonb)
    INTO v_sessions
    FROM (
        SELECT
            CASE WHEN s.status IN ('active', 'idle') AND s.is_revoked = FALSE THEN 1 ELSE 0 END AS sort_live,
            COALESCE(s.last_seen_at, s.logged_in_at) AS sort_time,
            jsonb_build_object(
                'id', s.id,
                'auth_session_id', s.auth_session_id,
                'user_id', s.user_id,
                'school_id', s.school_id,
                'user_email', COALESCE(NULLIF(u.email, ''), s.user_email),
                'user_full_name', COALESCE(NULLIF(u.full_name, ''), s.user_full_name),
                'user_role', COALESCE(u.role::TEXT, s.user_role),
                'user_photo_url', u.photo_url,
                'school_name', COALESCE(sch.name, s.school_name, 'Plateforme'),
                'school_code', sch.code,
                'school_logo_url', sch.logo_url,
                'school_is_active', COALESCE(sch.is_active, true),
                'desktop_name', s.desktop_name,
                'windows_user', s.windows_user,
                'device_label', s.device_label,
                'app_mode', s.app_mode,
                'app_surface', s.app_surface,
                'os_name', s.os_name,
                'browser_name', s.browser_name,
                'device_fingerprint', s.device_fingerprint,
                'ip_address', s.ip_address,
                'status', s.status,
                'is_revoked', s.is_revoked,
                'logged_in_at', s.logged_in_at,
                'last_seen_at', s.last_seen_at,
                'last_activity_at', s.last_activity_at,
                'inactive_at', s.inactive_at,
                'logged_out_at', s.logged_out_at,
                'revoked_at', s.revoked_at,
                'revoked_by_name', s.revoked_by_name,
                'revocation_reason', s.revocation_reason
            ) AS row_data
        FROM public.admin_sessions s
        LEFT JOIN public.users u ON u.id = s.user_id
        LEFT JOIN public.schools sch ON sch.id = s.school_id
        WHERE (v_effective_school IS NULL OR s.school_id = v_effective_school)
        ORDER BY sort_live DESC, sort_time DESC
        LIMIT v_limit
    ) t;

    RETURN jsonb_build_object(
        'success', true,
        'sessions', v_sessions,
        'server_now', NOW()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_sessions_snapshot(UUID, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_sessions_snapshot(UUID, INT) TO authenticated, service_role;

-- Update security_pre_request_guard & check_user_access_status so clients
-- distinguish per-device session revocation ('session_revoked') from school suspension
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

  -- Allow self-status & session-lifecycle RPCs so clients immediately read revocation/suspension reason
  v_path := lower(COALESCE(current_setting('request.path', true), ''));
  IF v_path LIKE '%/rpc/check_user_access_status%'
     OR v_path LIKE '%/rpc/check_school_active_status%'
     OR v_path LIKE '%/rpc/get_current_user_data%'
     OR v_path LIKE '%/rpc/heartbeat_admin_session%'
     OR v_path LIKE '%/rpc/mark_admin_session_inactive%'
     OR v_path LIKE '%/rpc/end_admin_session%' THEN
    RETURN;
  END IF;

  IF NOT public.is_session_valid() THEN
    RAISE EXCEPTION '401: Unauthorized - Session has been revoked or school subscription is inactive.'
      USING ERRCODE = 'PT401';
  END IF;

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
  v_ctx RECORD;
  v_session_id UUID;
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

  BEGIN
    v_session_id := (auth.jwt()->>'session_id')::UUID;
  EXCEPTION WHEN OTHERS THEN
    v_session_id := NULL;
  END;

  IF v_session_id IS NOT NULL THEN
    SELECT is_revoked, revocation_reason INTO v_ctx
    FROM public.active_session_contexts
    WHERE session_id = v_session_id
    LIMIT 1;
    IF FOUND AND v_ctx.is_revoked = TRUE THEN
      RETURN jsonb_build_object(
        'authenticated', true,
        'user_id', auth.uid(),
        'is_locked', true,
        'reason', 'session_revoked',
        'revocation_reason', v_ctx.revocation_reason
      );
    END IF;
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
