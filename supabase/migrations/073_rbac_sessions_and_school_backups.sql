-- ============================================================================
-- MIGRATION 073: STRICT SESSION RBAC (ADMIN vs STAFF vs SAAS CONSOLE) &
--                REAL MULTI-TENANT SCHOOL BACKUPS + ATOMIC FULL RESTORE
-- ============================================================================
-- 1. Enforces strict kick RBAC in public.revoke_admin_session:
--    - super_admin (SaaS Console): can kick & manipulate ALL accounts (owner, admin, staff).
--    - owner / admin: can delete & kick ONLY `staff` accounts within their school.
--    - staff: CANNOT kick anyone out (that is the single difference from admin).
-- 2. Provisions private `school-backups` storage bucket + RLS policies.
-- 3. Adds `public.school_backup_configs` and `public.school_backups` tables with
--    atomic full-database school snapshot (`create_school_backup_snapshot`),
--    scheduler (`run_due_school_backups` + optional pg_cron job), safe export
--    (`get_school_backup_payload`), and 1-click full restore
--    (`restore_school_backup_snapshot`) covering BOTH admin_dashboard & student app.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. STRICT SESSION KICK RBAC: revoke_admin_session
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.revoke_admin_session(UUID, UUID, UUID, TEXT);
DROP FUNCTION IF EXISTS public.revoke_admin_session(UUID, UUID, UUID, TEXT, UUID);

CREATE OR REPLACE FUNCTION public.revoke_admin_session(
    p_session_id UUID DEFAULT NULL,
    p_school_id UUID DEFAULT NULL,
    p_exclude_session_id UUID DEFAULT NULL,
    p_reason TEXT DEFAULT 'Déconnecté à distance par un administrateur',
    p_user_id UUID DEFAULT NULL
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
    v_target RECORD;
    v_revoked_rows JSONB := '[]'::jsonb;
    v_count INT := 0;
    v_auth_ids UUID[];
    v_rec RECORD;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '401: Non authentifié' USING ERRCODE = '42501';
    END IF;

    SELECT id, school_id, full_name, email, LOWER(role::TEXT) AS role
    INTO v_caller
    FROM public.users
    WHERE id = v_uid
    LIMIT 1;

    v_is_super := public.is_super_admin() OR COALESCE(v_caller.role, '') = 'super_admin';

    IF NOT v_is_super THEN
        IF COALESCE(v_caller.role, '') = 'staff' THEN
            RAISE EXCEPTION '403: Le rôle Staff ne peut déconnecter aucun appareil.'
                USING ERRCODE = '42501';
        END IF;

        IF COALESCE(v_caller.role, '') NOT IN ('owner', 'admin', 'manager') THEN
            RAISE EXCEPTION '403: Privilèges administrateur requis.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF p_session_id IS NULL AND p_school_id IS NULL AND p_user_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'p_session_id, p_school_id ou p_user_id requis'
        );
    END IF;

    -- Explicit 403 guard if a school admin/owner attempts to kick an Admin/Owner
    IF NOT v_is_super AND p_session_id IS NOT NULL THEN
        SELECT
            s.id,
            s.school_id,
            LOWER(COALESCE(NULLIF(u.role::TEXT, ''), s.user_role, 'admin')) AS eff_role
        INTO v_target
        FROM public.admin_sessions s
        LEFT JOIN public.users u ON u.id = s.user_id
        WHERE s.id = p_session_id
        LIMIT 1;

        IF FOUND THEN
            IF v_target.school_id IS DISTINCT FROM v_caller.school_id THEN
                RAISE EXCEPTION '403: Accès inter-établissement interdit.'
                    USING ERRCODE = '42501';
            END IF;
            IF v_target.eff_role <> 'staff' THEN
                RAISE EXCEPTION '403: Seule la Console SaaS peut déconnecter un compte Administrateur ou Propriétaire.'
                    USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;

    IF NOT v_is_super AND p_user_id IS NOT NULL THEN
        SELECT school_id, LOWER(role::TEXT) AS eff_role
        INTO v_target
        FROM public.users
        WHERE id = p_user_id
        LIMIT 1;

        IF FOUND THEN
            IF v_target.school_id IS DISTINCT FROM v_caller.school_id THEN
                RAISE EXCEPTION '403: Accès inter-établissement interdit.'
                    USING ERRCODE = '42501';
            END IF;
            IF COALESCE(v_target.eff_role, '') <> 'staff' THEN
                RAISE EXCEPTION '403: Seule la Console SaaS peut déconnecter un compte Administrateur ou Propriétaire.'
                    USING ERRCODE = '42501';
            END IF;
        END IF;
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
        FROM public.users u
        WHERE u.id = s.user_id
          AND s.is_revoked = FALSE
          AND s.status NOT IN ('logged_out', 'revoked', 'expired')
          AND (p_session_id IS NULL OR s.id = p_session_id)
          AND (p_school_id IS NULL OR s.school_id = p_school_id)
          AND (p_user_id IS NULL OR s.user_id = p_user_id)
          AND (p_exclude_session_id IS NULL OR s.id <> p_exclude_session_id)
          AND (
              v_is_super
              OR (
                  s.school_id = v_caller.school_id
                  AND v_caller.role IN ('owner', 'admin', 'manager')
                  AND LOWER(COALESCE(NULLIF(u.role::TEXT, ''), s.user_role, '')) = 'staff'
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
        'sessions', v_revoked_rows
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.revoke_admin_session(UUID, UUID, UUID, TEXT, UUID) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. SUPABASE STORAGE BUCKET 'school-backups' & MULTI-TENANT RLS
-- ---------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('school-backups', 'school-backups', FALSE, 52428800, ARRAY['application/json'])
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "school_backups_storage_select" ON storage.objects;
CREATE POLICY "school_backups_storage_select" ON storage.objects
    FOR SELECT
    TO authenticated
    USING (
        bucket_id = 'school-backups'
        AND (
            public.is_super_admin()
            OR (
                public.get_user_role() IN ('owner', 'admin', 'staff')
                AND (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
            )
        )
    );

DROP POLICY IF EXISTS "school_backups_storage_insert" ON storage.objects;
CREATE POLICY "school_backups_storage_insert" ON storage.objects
    FOR INSERT
    TO authenticated
    WITH CHECK (
        bucket_id = 'school-backups'
        AND (
            public.is_super_admin()
            OR (
                public.get_user_role() IN ('owner', 'admin', 'staff')
                AND (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
            )
        )
    );

DROP POLICY IF EXISTS "school_backups_storage_delete" ON storage.objects;
CREATE POLICY "school_backups_storage_delete" ON storage.objects
    FOR DELETE
    TO authenticated
    USING (
        bucket_id = 'school-backups'
        AND (
            public.is_super_admin()
            OR (
                public.get_user_role() IN ('owner', 'admin', 'staff')
                AND (storage.foldername(name))[1] = public.get_user_school_id()::TEXT
            )
        )
    );

-- ---------------------------------------------------------------------------
-- 3. SCHOOL BACKUP CONFIGS & SNAPSHOTS TABLES
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.school_backup_configs (
    school_id UUID PRIMARY KEY REFERENCES public.schools(id) ON DELETE CASCADE,
    auto_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    cycle TEXT NOT NULL DEFAULT 'daily' CHECK (cycle IN ('6h', '12h', 'daily', 'weekly', 'monthly')),
    last_backup_at TIMESTAMPTZ,
    next_backup_at TIMESTAMPTZ,
    retention_count INT NOT NULL DEFAULT 30,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.school_backups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    filename TEXT NOT NULL,
    trigger_type TEXT NOT NULL DEFAULT 'manual' CHECK (trigger_type IN ('manual', 'scheduled', 'pre_restore')),
    cycle TEXT NOT NULL DEFAULT 'daily',
    status TEXT NOT NULL DEFAULT 'success' CHECK (status IN ('success', 'failed')),
    size_bytes BIGINT NOT NULL DEFAULT 0,
    storage_path TEXT,
    summary JSONB NOT NULL DEFAULT '{}'::jsonb,
    snapshot_data JSONB NOT NULL,
    auth_snapshot JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    restored_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_school_backups_school_created
    ON public.school_backups(school_id, created_at DESC);

ALTER TABLE public.school_backup_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_backups ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "school_backup_configs_select" ON public.school_backup_configs;
CREATE POLICY "school_backup_configs_select" ON public.school_backup_configs
    FOR SELECT
    TO authenticated
    USING (
        public.is_super_admin()
        OR (
            school_id = public.get_user_school_id()
            AND public.get_user_role() IN ('owner', 'admin', 'staff')
        )
    );

DROP POLICY IF EXISTS "school_backup_configs_manage" ON public.school_backup_configs;
CREATE POLICY "school_backup_configs_manage" ON public.school_backup_configs
    FOR ALL
    TO authenticated
    USING (
        public.is_super_admin()
        OR (
            school_id = public.get_user_school_id()
            AND public.get_user_role() IN ('owner', 'admin', 'staff')
        )
    )
    WITH CHECK (
        public.is_super_admin()
        OR (
            school_id = public.get_user_school_id()
            AND public.get_user_role() IN ('owner', 'admin', 'staff')
        )
    );

DROP POLICY IF EXISTS "school_backups_select" ON public.school_backups;
CREATE POLICY "school_backups_select" ON public.school_backups
    FOR SELECT
    TO authenticated
    USING (
        public.is_super_admin()
        OR (
            school_id = public.get_user_school_id()
            AND public.get_user_role() IN ('owner', 'admin', 'staff')
        )
    );

-- ---------------------------------------------------------------------------
-- 4. INTERNAL HELPER FUNCTIONS FOR ATOMIC SNAPSHOTS & RESTORE
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._backup_compute_next_at(
    p_from TIMESTAMPTZ,
    p_cycle TEXT
)
RETURNS TIMESTAMPTZ
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE COALESCE(LOWER(p_cycle), 'daily')
        WHEN '6h' THEN COALESCE(p_from, NOW()) + INTERVAL '6 hours'
        WHEN '12h' THEN COALESCE(p_from, NOW()) + INTERVAL '12 hours'
        WHEN 'weekly' THEN COALESCE(p_from, NOW()) + INTERVAL '7 days'
        WHEN 'monthly' THEN COALESCE(p_from, NOW()) + INTERVAL '30 days'
        ELSE COALESCE(p_from, NOW()) + INTERVAL '1 day'
    END;
$$;

CREATE OR REPLACE FUNCTION public._backup_assert_school_access(
    p_requested_school_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_caller RECORD;
    v_school_id UUID;
BEGIN
    IF auth.role() = 'service_role' THEN
        IF p_requested_school_id IS NULL THEN
            RAISE EXCEPTION '400: school_id requis' USING ERRCODE = '22023';
        END IF;
        RETURN p_requested_school_id;
    END IF;

    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '401: Non authentifié' USING ERRCODE = '42501';
    END IF;

    SELECT id, school_id, LOWER(role::TEXT) AS role
    INTO v_caller
    FROM public.users
    WHERE id = v_uid
    LIMIT 1;

    IF public.is_super_admin() OR COALESCE(v_caller.role, '') = 'super_admin' THEN
        v_school_id := COALESCE(p_requested_school_id, v_caller.school_id);
        IF v_school_id IS NULL THEN
            RAISE EXCEPTION '400: school_id requis' USING ERRCODE = '22023';
        END IF;
        RETURN v_school_id;
    END IF;

    IF COALESCE(v_caller.role, '') NOT IN ('owner', 'admin', 'staff') THEN
        RAISE EXCEPTION '403: Accès réservé à la direction et au staff de l''école.'
            USING ERRCODE = '42501';
    END IF;

    IF p_requested_school_id IS NOT NULL AND p_requested_school_id <> v_caller.school_id THEN
        RAISE EXCEPTION '403: Opération de sauvegarde inter-école refusée.'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_caller.school_id;
END;
$$;

CREATE OR REPLACE FUNCTION public._backup_export_school_rows(
    p_table TEXT,
    p_school_id UUID,
    p_class_ids UUID[],
    p_user_ids UUID[],
    p_grade_ids UUID[],
    p_announcement_ids UUID[],
    p_suggestion_ids UUID[]
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exists BOOLEAN;
    v_has_school_id BOOLEAN;
    v_has_class_id BOOLEAN;
    v_has_user_id BOOLEAN;
    v_has_student_id BOOLEAN;
    v_has_grade_id BOOLEAN;
    v_has_announcement_id BOOLEAN;
    v_has_suggestion_id BOOLEAN;
    v_where TEXT := 'FALSE';
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT to_regclass(format('public.%I', p_table)) IS NOT NULL INTO v_exists;
    IF NOT v_exists THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT
        bool_or(column_name = 'school_id'),
        bool_or(column_name = 'class_id'),
        bool_or(column_name = 'user_id'),
        bool_or(column_name = 'student_id'),
        bool_or(column_name = 'grade_id'),
        bool_or(column_name = 'announcement_id'),
        bool_or(column_name = 'suggestion_id')
    INTO
        v_has_school_id,
        v_has_class_id,
        v_has_user_id,
        v_has_student_id,
        v_has_grade_id,
        v_has_announcement_id,
        v_has_suggestion_id
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = p_table;

    IF p_table = 'schools' THEN
        v_where := format('id = %L::uuid', p_school_id);
    ELSIF p_table = 'users' THEN
        v_where := format('school_id = %L::uuid AND COALESCE(role::text, '''') <> ''super_admin''', p_school_id);
    ELSIF COALESCE(v_has_school_id, FALSE) THEN
        v_where := format('school_id = %L::uuid', p_school_id);
    ELSIF p_table = 'enrollments' AND COALESCE(v_has_class_id, FALSE) AND COALESCE(v_has_user_id, FALSE) THEN
        v_where := format('class_id = ANY(%L::uuid[]) OR user_id = ANY(%L::uuid[])', p_class_ids, p_user_ids);
    ELSIF COALESCE(v_has_class_id, FALSE) THEN
        v_where := format('class_id = ANY(%L::uuid[])', p_class_ids);
    ELSIF COALESCE(v_has_grade_id, FALSE) THEN
        v_where := format('grade_id = ANY(%L::uuid[])', p_grade_ids);
    ELSIF COALESCE(v_has_announcement_id, FALSE) THEN
        v_where := format('announcement_id = ANY(%L::uuid[])', p_announcement_ids);
    ELSIF COALESCE(v_has_suggestion_id, FALSE) THEN
        v_where := format('suggestion_id = ANY(%L::uuid[])', p_suggestion_ids);
    ELSIF COALESCE(v_has_student_id, FALSE) THEN
        v_where := format('student_id = ANY(%L::uuid[])', p_user_ids);
    ELSIF COALESCE(v_has_user_id, FALSE) THEN
        v_where := format('user_id = ANY(%L::uuid[])', p_user_ids);
    END IF;

    EXECUTE format(
        'SELECT COALESCE(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) FROM public.%I t WHERE %s',
        p_table,
        v_where
    )
    INTO v_rows;

    RETURN COALESCE(v_rows, '[]'::jsonb);
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[BackupExport] Table % skipped: %', p_table, SQLERRM;
    RETURN '[]'::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public._backup_upsert_table(
    p_table TEXT,
    p_rows JSONB
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exists BOOLEAN;
    v_has_id BOOLEAN;
    v_cols_list TEXT[];
    v_cols_csv TEXT;
    v_update_csv TEXT;
    v_count INT := 0;
BEGIN
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) = 0 THEN
        RETURN 0;
    END IF;

    SELECT to_regclass(format('public.%I', p_table)) IS NOT NULL INTO v_exists;
    IF NOT v_exists THEN
        RETURN 0;
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = p_table
          AND column_name = 'id'
    ) INTO v_has_id;

    -- Use intersection of target table's non-generated columns and keys present in rows
    SELECT ARRAY_AGG(c.column_name ORDER BY c.ordinal_position)
    INTO v_cols_list
    FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name = p_table
      AND c.is_generated = 'NEVER'
      AND EXISTS (
          SELECT 1
          FROM jsonb_array_elements(p_rows) elem
          WHERE elem ? c.column_name
      );

    IF v_cols_list IS NULL OR array_length(v_cols_list, 1) IS NULL THEN
        RETURN 0;
    END IF;

    SELECT string_agg(format('%I', col), ', ')
    INTO v_cols_csv
    FROM unnest(v_cols_list) AS col;

    IF v_has_id THEN
        SELECT string_agg(format('%1$I = EXCLUDED.%1$I', col), ', ')
        INTO v_update_csv
        FROM unnest(v_cols_list) AS col
        WHERE col <> 'id';

        IF v_update_csv IS NOT NULL AND length(v_update_csv) > 0 THEN
            EXECUTE format(
                'WITH upserted AS (
                    INSERT INTO public.%1$I (%2$s)
                    SELECT %2$s FROM jsonb_populate_recordset(NULL::public.%1$I, $1)
                    ON CONFLICT (id) DO UPDATE SET %3$s
                    RETURNING 1
                ) SELECT COUNT(*)::INT FROM upserted',
                p_table,
                v_cols_csv,
                v_update_csv
            )
            USING p_rows
            INTO v_count;
        ELSE
            EXECUTE format(
                'WITH upserted AS (
                    INSERT INTO public.%1$I (%2$s)
                    SELECT %2$s FROM jsonb_populate_recordset(NULL::public.%1$I, $1)
                    ON CONFLICT (id) DO NOTHING
                    RETURNING 1
                ) SELECT COUNT(*)::INT FROM upserted',
                p_table,
                v_cols_csv
            )
            USING p_rows
            INTO v_count;
        END IF;
    ELSE
        EXECUTE format(
            'WITH inserted AS (
                INSERT INTO public.%1$I (%2$s)
                SELECT %2$s FROM jsonb_populate_recordset(NULL::public.%1$I, $1)
                ON CONFLICT DO NOTHING
                RETURNING 1
            ) SELECT COUNT(*)::INT FROM inserted',
            p_table,
            v_cols_csv
        )
        USING p_rows
        INTO v_count;
    END IF;

    RETURN COALESCE(v_count, 0);
END;
$$;

-- Helper: returns array of UUIDs inside a JSONB object array
CREATE OR REPLACE FUNCTION public._backup_json_ids(p_rows JSONB)
RETURNS UUID[]
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT COALESCE(
        ARRAY_AGG((elem->>'id')::uuid) FILTER (
            WHERE elem ? 'id'
              AND (elem->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        ),
        ARRAY[]::uuid[]
    )
    FROM jsonb_array_elements(COALESCE(p_rows, '[]'::jsonb)) elem;
$$;

CREATE OR REPLACE FUNCTION public._backup_prune_post_snapshot(
    p_table TEXT,
    p_school_id UUID,
    p_keep_ids UUID[],
    p_scope_ids UUID[],
    p_scope_col TEXT DEFAULT 'school_id',
    p_caller_uid UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exists BOOLEAN;
    v_has_col BOOLEAN;
BEGIN
    SELECT to_regclass(format('public.%I', p_table)) IS NOT NULL INTO v_exists;
    IF NOT v_exists THEN
        RETURN;
    END IF;

    IF p_scope_col = 'school_id' THEN
        SELECT EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = p_table AND column_name = 'school_id'
        ) INTO v_has_col;
        IF NOT v_has_col THEN
            RETURN;
        END IF;

        IF p_table = 'users' THEN
            EXECUTE format(
                'DELETE FROM public.users
                 WHERE school_id = $1
                   AND COALESCE(role::text, '''') <> ''super_admin''
                   AND ($3 IS NULL OR id <> $3)
                   AND NOT (id = ANY($2))',
                p_table
            ) USING p_school_id, COALESCE(p_keep_ids, ARRAY[]::uuid[]), p_caller_uid;
        ELSE
            EXECUTE format(
                'DELETE FROM public.%I WHERE school_id = $1 AND NOT (id = ANY($2))',
                p_table
            ) USING p_school_id, COALESCE(p_keep_ids, ARRAY[]::uuid[]);
        END IF;
    ELSE
        SELECT EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = p_table AND column_name = p_scope_col
        ) INTO v_has_col;
        IF NOT v_has_col THEN
            RETURN;
        END IF;

        IF p_scope_ids IS NOT NULL AND array_length(p_scope_ids, 1) > 0 THEN
            EXECUTE format(
                'DELETE FROM public.%I WHERE %I = ANY($1) AND NOT (id = ANY($2))',
                p_table,
                p_scope_col
            ) USING p_scope_ids, COALESCE(p_keep_ids, ARRAY[]::uuid[]);
        END IF;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[BackupPrune] Table % prune warning: %', p_table, SQLERRM;
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. PUBLIC RPCs: CREATE, LIST/CONFIG, UPDATE SCHEDULE, PAYLOAD, RESTORE, RUN DUE
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_school_backup_snapshot(
    p_school_id UUID DEFAULT NULL,
    p_trigger_type TEXT DEFAULT 'manual',
    p_filename TEXT DEFAULT NULL,
    p_storage_path TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
    v_school_id UUID;
    v_trigger TEXT := CASE WHEN p_trigger_type IN ('manual', 'scheduled', 'pre_restore') THEN p_trigger_type ELSE 'manual' END;
    v_now TIMESTAMPTZ := NOW();
    v_cfg RECORD;
    v_filename TEXT;
    v_storage_path TEXT;
    v_class_ids UUID[] := ARRAY[]::uuid[];
    v_user_ids UUID[] := ARRAY[]::uuid[];
    v_grade_ids UUID[] := ARRAY[]::uuid[];
    v_ann_ids UUID[] := ARRAY[]::uuid[];
    v_sug_ids UUID[] := ARRAY[]::uuid[];
    v_schools JSONB;
    v_academic_years JSONB;
    v_semesters JSONB;
    v_vacations JSONB;
    v_exams JSONB;
    v_buildings JSONB;
    v_floors JSONB;
    v_rooms JSONB;
    v_subjects JSONB;
    v_curriculum JSONB;
    v_subject_exam_cfg JSONB;
    v_classes JSONB;
    v_groups JSONB;
    v_users JSONB;
    v_enrollments JSONB;
    v_teacher_assignments JSONB;
    v_subject_offerings JSONB;
    v_timetable_slots JSONB;
    v_absences JSONB;
    v_absence_records JSONB;
    v_grades JSONB;
    v_grade_components JSONB;
    v_payment_plans JSONB;
    v_payment_pricing JSONB;
    v_payments JSONB;
    v_announcements JSONB;
    v_announcements_global JSONB;
    v_announcements_class JSONB;
    v_announcements_student JSONB;
    v_announcement_attachments JSONB;
    v_documents JSONB;
    v_suggestions JSONB;
    v_suggestion_attachments JSONB;
    v_suggestion_replies JSONB;
    v_student_seen_items JSONB;
    v_pwd_resets JSONB;
    v_user_perms JSONB;
    v_manager_perms JSONB;
    v_auth_snapshot JSONB := '[]'::jsonb;
    v_summary JSONB;
    v_snapshot JSONB;
    v_size_bytes BIGINT;
    v_backup_id UUID;
    v_cycle TEXT := 'daily';
BEGIN
    v_school_id := public._backup_assert_school_access(p_school_id);

    INSERT INTO public.school_backup_configs (school_id, auto_enabled, cycle, next_backup_at)
    VALUES (v_school_id, TRUE, 'daily', public._backup_compute_next_at(v_now, 'daily'))
    ON CONFLICT (school_id) DO NOTHING;

    SELECT * INTO v_cfg
    FROM public.school_backup_configs
    WHERE school_id = v_school_id;

    v_cycle := COALESCE(v_cfg.cycle, 'daily');
    v_filename := COALESCE(
        NULLIF(trim(p_filename), ''),
        format('backup_%s_%s.json', replace(v_school_id::text, '-', ''), to_char(v_now AT TIME ZONE 'UTC', 'YYYYMMDD_HH24MISS'))
    );
    v_storage_path := COALESCE(
        NULLIF(trim(p_storage_path), ''),
        format('%s/%s', v_school_id::text, v_filename)
    );

    -- Gather parent scope ID lists first
    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
    INTO v_class_ids
    FROM public.classes
    WHERE school_id = v_school_id;

    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
    INTO v_user_ids
    FROM public.users
    WHERE school_id = v_school_id
      AND COALESCE(role::text, '') <> 'super_admin';

    IF to_regclass('public.grades') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_grade_ids
        FROM public.grades
        WHERE school_id = v_school_id;
    END IF;

    IF to_regclass('public.announcements') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_ann_ids
        FROM public.announcements
        WHERE school_id = v_school_id;
    END IF;

    IF to_regclass('public.suggestions') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_sug_ids
        FROM public.suggestions
        WHERE school_id = v_school_id;
    END IF;

    -- Export all school-scoped tables cleanly
    v_schools := public._backup_export_school_rows('schools', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_academic_years := public._backup_export_school_rows('academic_years', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_semesters := public._backup_export_school_rows('semesters', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_vacations := public._backup_export_school_rows('vacation_periods', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_exams := public._backup_export_school_rows('exam_periods', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_buildings := public._backup_export_school_rows('buildings', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_floors := public._backup_export_school_rows('floors', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_rooms := public._backup_export_school_rows('rooms', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_subjects := public._backup_export_school_rows('subjects', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_curriculum := public._backup_export_school_rows('curriculum', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_subject_exam_cfg := public._backup_export_school_rows('subject_exam_config', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_classes := public._backup_export_school_rows('classes', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_groups := public._backup_export_school_rows('groups', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_users := public._backup_export_school_rows('users', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_enrollments := public._backup_export_school_rows('enrollments', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_teacher_assignments := public._backup_export_school_rows('teacher_assignments', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_subject_offerings := public._backup_export_school_rows('subject_offerings', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_timetable_slots := public._backup_export_school_rows('timetable_slots', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_absences := public._backup_export_school_rows('absences', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_absence_records := public._backup_export_school_rows('absence_records', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_grades := public._backup_export_school_rows('grades', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_grade_components := public._backup_export_school_rows('grade_components', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_payment_plans := public._backup_export_school_rows('payment_plans', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_payment_pricing := public._backup_export_school_rows('payment_pricing', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_payments := public._backup_export_school_rows('payments', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_announcements := public._backup_export_school_rows('announcements', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_announcements_global := public._backup_export_school_rows('announcements_global', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_announcements_class := public._backup_export_school_rows('announcements_class', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_announcements_student := public._backup_export_school_rows('announcements_student', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_announcement_attachments := public._backup_export_school_rows('announcement_attachments', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_documents := public._backup_export_school_rows('documents', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_suggestions := public._backup_export_school_rows('suggestions', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_suggestion_attachments := public._backup_export_school_rows('suggestion_attachments', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_suggestion_replies := public._backup_export_school_rows('suggestion_replies', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_student_seen_items := public._backup_export_school_rows('student_seen_items', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_pwd_resets := public._backup_export_school_rows('password_reset_requests', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_user_perms := public._backup_export_school_rows('user_permissions', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);
    v_manager_perms := public._backup_export_school_rows('manager_permissions', v_school_id, v_class_ids, v_user_ids, v_grade_ids, v_ann_ids, v_sug_ids);

    -- Preserve auth.users encrypted credentials for exact user recreation on restore
    IF v_user_ids IS NOT NULL AND array_length(v_user_ids, 1) > 0 THEN
        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', au.id,
                    'email', au.email,
                    'encrypted_password', au.encrypted_password,
                    'raw_user_meta_data', au.raw_user_meta_data,
                    'raw_app_meta_data', au.raw_app_meta_data,
                    'created_at', au.created_at
                )
            ),
            '[]'::jsonb
        )
        INTO v_auth_snapshot
        FROM auth.users au
        WHERE au.id = ANY(v_user_ids);
    END IF;

    v_summary := jsonb_build_object(
        'users', jsonb_array_length(v_users),
        'students', (SELECT COUNT(*)::int FROM jsonb_array_elements(v_users) e WHERE e->>'role' = 'student'),
        'teachers', (SELECT COUNT(*)::int FROM jsonb_array_elements(v_users) e WHERE e->>'role' = 'teacher'),
        'admins_staff', (SELECT COUNT(*)::int FROM jsonb_array_elements(v_users) e WHERE e->>'role' IN ('owner', 'admin', 'staff')),
        'classes', jsonb_array_length(v_classes),
        'subjects', jsonb_array_length(v_subjects),
        'grades', jsonb_array_length(v_grades),
        'absences', jsonb_array_length(v_absences) + jsonb_array_length(v_absence_records),
        'payments', jsonb_array_length(v_payments),
        'timetable_slots', jsonb_array_length(v_timetable_slots),
        'announcements', jsonb_array_length(v_announcements) + jsonb_array_length(v_announcements_global) + jsonb_array_length(v_announcements_class),
        'documents', jsonb_array_length(v_documents),
        'enrollments', jsonb_array_length(v_enrollments)
    );

    v_snapshot := jsonb_build_object(
        'schools', v_schools,
        'academic_years', v_academic_years,
        'semesters', v_semesters,
        'vacation_periods', v_vacations,
        'exam_periods', v_exams,
        'buildings', v_buildings,
        'floors', v_floors,
        'rooms', v_rooms,
        'subjects', v_subjects,
        'curriculum', v_curriculum,
        'subject_exam_config', v_subject_exam_cfg,
        'classes', v_classes,
        'groups', v_groups,
        'users', v_users,
        'enrollments', v_enrollments,
        'teacher_assignments', v_teacher_assignments,
        'subject_offerings', v_subject_offerings,
        'timetable_slots', v_timetable_slots,
        'absences', v_absences,
        'absence_records', v_absence_records,
        'grades', v_grades,
        'grade_components', v_grade_components,
        'payment_plans', v_payment_plans,
        'payment_pricing', v_payment_pricing,
        'payments', v_payments,
        'announcements', v_announcements,
        'announcements_global', v_announcements_global,
        'announcements_class', v_announcements_class,
        'announcements_student', v_announcements_student,
        'announcement_attachments', v_announcement_attachments,
        'documents', v_documents,
        'suggestions', v_suggestions,
        'suggestion_attachments', v_suggestion_attachments,
        'suggestion_replies', v_suggestion_replies,
        'student_seen_items', v_student_seen_items,
        'password_reset_requests', v_pwd_resets,
        'user_permissions', v_user_perms,
        'manager_permissions', v_manager_perms
    );

    v_size_bytes := octet_length(v_snapshot::text)::BIGINT;

    INSERT INTO public.school_backups (
        school_id, filename, trigger_type, cycle, status,
        size_bytes, storage_path, summary, snapshot_data,
        auth_snapshot, created_by, created_at
    ) VALUES (
        v_school_id, v_filename, v_trigger, v_cycle, 'success',
        v_size_bytes, v_storage_path, v_summary, v_snapshot,
        v_auth_snapshot, auth.uid(), v_now
    )
    RETURNING id INTO v_backup_id;

    -- Update schedule config timestamps
    IF v_trigger <> 'pre_restore' THEN
        UPDATE public.school_backup_configs
        SET
            last_backup_at = v_now,
            next_backup_at = public._backup_compute_next_at(v_now, cycle),
            updated_at = v_now
        WHERE school_id = v_school_id;
    END IF;

    -- Prune old backups beyond retention_count
    DELETE FROM public.school_backups
    WHERE school_id = v_school_id
      AND id NOT IN (
          SELECT id
          FROM public.school_backups
          WHERE school_id = v_school_id
          ORDER BY created_at DESC
          LIMIT GREATEST(COALESCE(v_cfg.retention_count, 30), 10)
      );

    SELECT * INTO v_cfg
    FROM public.school_backup_configs
    WHERE school_id = v_school_id;

    RETURN jsonb_build_object(
        'success', true,
        'backup', jsonb_build_object(
            'id', v_backup_id,
            'school_id', v_school_id,
            'filename', v_filename,
            'trigger_type', v_trigger,
            'cycle', v_cycle,
            'status', 'success',
            'size_bytes', v_size_bytes,
            'storage_path', v_storage_path,
            'summary', v_summary,
            'created_at', v_now,
            'restored_at', NULL
        ),
        'config', jsonb_build_object(
            'school_id', v_cfg.school_id,
            'auto_enabled', v_cfg.auto_enabled,
            'cycle', v_cfg.cycle,
            'last_backup_at', v_cfg.last_backup_at,
            'next_backup_at', v_cfg.next_backup_at
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_school_backups_overview(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID;
    v_cfg RECORD;
    v_backups JSONB := '[]'::jsonb;
    v_cron_available BOOLEAN := FALSE;
BEGIN
    v_school_id := public._backup_assert_school_access(p_school_id);

    INSERT INTO public.school_backup_configs (school_id, auto_enabled, cycle, next_backup_at)
    VALUES (v_school_id, TRUE, 'daily', public._backup_compute_next_at(NOW(), 'daily'))
    ON CONFLICT (school_id) DO NOTHING;

    SELECT * INTO v_cfg
    FROM public.school_backup_configs
    WHERE school_id = v_school_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', b.id,
                'school_id', b.school_id,
                'filename', b.filename,
                'trigger_type', b.trigger_type,
                'cycle', b.cycle,
                'status', b.status,
                'size_bytes', b.size_bytes,
                'storage_path', b.storage_path,
                'summary', b.summary,
                'created_at', b.created_at,
                'restored_at', b.restored_at
            )
            ORDER BY b.created_at DESC
        ),
        '[]'::jsonb
    )
    INTO v_backups
    FROM public.school_backups b
    WHERE b.school_id = v_school_id;

    SELECT EXISTS (
        SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
    ) INTO v_cron_available;

    RETURN jsonb_build_object(
        'success', true,
        'server_cron_active', v_cron_available,
        'config', jsonb_build_object(
            'school_id', v_cfg.school_id,
            'auto_enabled', v_cfg.auto_enabled,
            'cycle', v_cfg.cycle,
            'last_backup_at', v_cfg.last_backup_at,
            'next_backup_at', v_cfg.next_backup_at
        ),
        'backups', v_backups
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.save_school_backup_config(
    p_school_id UUID DEFAULT NULL,
    p_auto_enabled BOOLEAN DEFAULT NULL,
    p_cycle TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID;
    v_cfg RECORD;
    v_cycle TEXT;
    v_auto BOOLEAN;
    v_base TIMESTAMPTZ;
BEGIN
    v_school_id := public._backup_assert_school_access(p_school_id);

    INSERT INTO public.school_backup_configs (school_id, auto_enabled, cycle, next_backup_at)
    VALUES (v_school_id, TRUE, 'daily', public._backup_compute_next_at(NOW(), 'daily'))
    ON CONFLICT (school_id) DO NOTHING;

    SELECT * INTO v_cfg
    FROM public.school_backup_configs
    WHERE school_id = v_school_id;

    v_auto := COALESCE(p_auto_enabled, v_cfg.auto_enabled, TRUE);
    v_cycle := CASE
        WHEN LOWER(COALESCE(p_cycle, v_cfg.cycle, 'daily')) IN ('6h', '12h', 'daily', 'weekly', 'monthly')
            THEN LOWER(COALESCE(p_cycle, v_cfg.cycle, 'daily'))
        ELSE 'daily'
    END;
    v_base := COALESCE(v_cfg.last_backup_at, NOW());

    UPDATE public.school_backup_configs
    SET
        auto_enabled = v_auto,
        cycle = v_cycle,
        next_backup_at = CASE
            WHEN v_auto THEN public._backup_compute_next_at(v_base, v_cycle)
            ELSE NULL
        END,
        updated_at = NOW()
    WHERE school_id = v_school_id
    RETURNING * INTO v_cfg;

    RETURN jsonb_build_object(
        'success', true,
        'config', jsonb_build_object(
            'school_id', v_cfg.school_id,
            'auto_enabled', v_cfg.auto_enabled,
            'cycle', v_cfg.cycle,
            'last_backup_at', v_cfg.last_backup_at,
            'next_backup_at', v_cfg.next_backup_at
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_school_backup_payload(
    p_backup_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_bkp RECORD;
BEGIN
    SELECT id, school_id, filename, created_at, summary, snapshot_data
    INTO v_bkp
    FROM public.school_backups
    WHERE id = p_backup_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION '404: Sauvegarde introuvable.' USING ERRCODE = 'P0002';
    END IF;

    PERFORM public._backup_assert_school_access(v_bkp.school_id);

    RETURN jsonb_build_object(
        'version', '2.0',
        'app', 'Taalim School SaaS Suite',
        'backup_id', v_bkp.id,
        'school_id', v_bkp.school_id,
        'filename', v_bkp.filename,
        'created_at', v_bkp.created_at,
        'summary', v_bkp.summary,
        'data', v_bkp.snapshot_data
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_school_backup(
    p_backup_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_bkp RECORD;
BEGIN
    SELECT id, school_id, storage_path
    INTO v_bkp
    FROM public.school_backups
    WHERE id = p_backup_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Sauvegarde introuvable');
    END IF;

    PERFORM public._backup_assert_school_access(v_bkp.school_id);

    DELETE FROM public.school_backups WHERE id = p_backup_id;

    RETURN jsonb_build_object(
        'success', true,
        'backup_id', p_backup_id,
        'storage_path', v_bkp.storage_path
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.run_due_school_backup_for_school(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_school_id UUID;
    v_cfg RECORD;
    v_res JSONB;
BEGIN
    v_school_id := public._backup_assert_school_access(p_school_id);

    INSERT INTO public.school_backup_configs (school_id, auto_enabled, cycle, next_backup_at)
    VALUES (v_school_id, TRUE, 'daily', public._backup_compute_next_at(NOW(), 'daily'))
    ON CONFLICT (school_id) DO NOTHING;

    SELECT * INTO v_cfg
    FROM public.school_backup_configs
    WHERE school_id = v_school_id;

    IF COALESCE(v_cfg.auto_enabled, FALSE)
       AND (v_cfg.last_backup_at IS NULL OR COALESCE(v_cfg.next_backup_at, v_cfg.last_backup_at) <= NOW())
    THEN
        v_res := public.create_school_backup_snapshot(v_school_id, 'scheduled');
        RETURN jsonb_build_object('ran', true, 'result', v_res);
    END IF;

    RETURN jsonb_build_object('ran', false);
END;
$$;

CREATE OR REPLACE FUNCTION public.run_due_school_backups()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_cfg RECORD;
    v_count INT := 0;
    v_errors JSONB := '[]'::jsonb;
BEGIN
    FOR v_cfg IN
        SELECT c.school_id
        FROM public.school_backup_configs c
        JOIN public.schools s ON s.id = c.school_id
        WHERE c.auto_enabled = TRUE
          AND COALESCE(s.is_active, TRUE) = TRUE
          AND (
              c.last_backup_at IS NULL
              OR COALESCE(c.next_backup_at, public._backup_compute_next_at(c.last_backup_at, c.cycle)) <= NOW()
          )
    LOOP
        BEGIN
            PERFORM public.create_school_backup_snapshot(v_cfg.school_id, 'scheduled');
            v_count := v_count + 1;
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_object('school_id', v_cfg.school_id, 'error', SQLERRM);
        END;
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'backups_created', v_count,
        'errors', v_errors
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.restore_school_backup_snapshot(
    p_backup_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
    v_bkp RECORD;
    v_school_id UUID;
    v_caller_uid UUID := auth.uid();
    v_pre_restore JSONB;
    v_data JSONB;
    v_auth_row RECORD;
    v_counts JSONB := '{}'::jsonb;
    v_n INT;
    v_keep_user_ids UUID[];
    v_keep_class_ids UUID[];
    v_keep_grade_ids UUID[];
    v_keep_ann_ids UUID[];
    v_keep_sug_ids UUID[];
    v_scope_user_ids UUID[];
    v_scope_class_ids UUID[];
    v_scope_grade_ids UUID[];
    v_scope_ann_ids UUID[];
    v_scope_sug_ids UUID[];
BEGIN
    SELECT * INTO v_bkp
    FROM public.school_backups
    WHERE id = p_backup_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION '404: Sauvegarde introuvable.' USING ERRCODE = 'P0002';
    END IF;

    v_school_id := public._backup_assert_school_access(v_bkp.school_id);
    v_data := v_bkp.snapshot_data;

    IF v_data IS NULL OR jsonb_typeof(v_data) <> 'object' THEN
        RAISE EXCEPTION '400: Instantané de sauvegarde invalide ou corrompu.' USING ERRCODE = '22023';
    END IF;

    -- 1. Automatic pre-restore safety snapshot of current state
    v_pre_restore := public.create_school_backup_snapshot(
        v_school_id,
        'pre_restore',
        format('pre_restore_%s_%s.json', replace(v_school_id::text, '-', ''), to_char(NOW() AT TIME ZONE 'UTC', 'YYYYMMDD_HH24MISS'))
    );

    -- Gather IDs to keep from snapshot
    v_keep_user_ids := public._backup_json_ids(v_data->'users');
    v_keep_class_ids := public._backup_json_ids(v_data->'classes');
    v_keep_grade_ids := public._backup_json_ids(v_data->'grades');
    v_keep_ann_ids := public._backup_json_ids(v_data->'announcements');
    v_keep_sug_ids := public._backup_json_ids(v_data->'suggestions');

    -- Current live scope IDs for this school (strictly multi-tenant bounded)
    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
    INTO v_scope_user_ids
    FROM public.users
    WHERE school_id = v_school_id AND COALESCE(role::text, '') <> 'super_admin';

    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
    INTO v_scope_class_ids
    FROM public.classes
    WHERE school_id = v_school_id;

    IF to_regclass('public.grades') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_scope_grade_ids
        FROM public.grades
        WHERE school_id = v_school_id;
    END IF;

    IF to_regclass('public.announcements') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_scope_ann_ids
        FROM public.announcements
        WHERE school_id = v_school_id;
    END IF;

    IF to_regclass('public.suggestions') IS NOT NULL THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::uuid[])
        INTO v_scope_sug_ids
        FROM public.suggestions
        WHERE school_id = v_school_id;
    END IF;

    -- 2. Re-create missing auth.users accounts (deleted students/teachers/staff/admins)
    FOR v_auth_row IN
        SELECT *
        FROM jsonb_to_recordset(COALESCE(v_bkp.auth_snapshot, '[]'::jsonb)) AS a(
            id UUID,
            email TEXT,
            encrypted_password TEXT,
            raw_user_meta_data JSONB,
            raw_app_meta_data JSONB,
            created_at TIMESTAMPTZ
        )
    LOOP
        IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_auth_row.id) THEN
            -- Remove newer duplicate account with same email in the SAME school if re-created after backup
            DELETE FROM auth.users au
            USING public.users pu
            WHERE au.id = pu.id
              AND pu.school_id = v_school_id
              AND LOWER(au.email) = LOWER(v_auth_row.email)
              AND au.id <> v_auth_row.id;

            IF NOT EXISTS (SELECT 1 FROM auth.users WHERE LOWER(email) = LOWER(v_auth_row.email)) THEN
                INSERT INTO auth.users (
                    instance_id, id, aud, role, email, encrypted_password,
                    email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                    created_at, updated_at, confirmation_token, recovery_token, email_change_token_new, email_change
                ) VALUES (
                    '00000000-0000-0000-0000-000000000000',
                    v_auth_row.id,
                    'authenticated',
                    'authenticated',
                    v_auth_row.email,
                    COALESCE(NULLIF(v_auth_row.encrypted_password, ''), extensions.crypt('Restored2026!', extensions.gen_salt('bf'))),
                    NOW(),
                    COALESCE(v_auth_row.raw_app_meta_data, '{"provider":"email","providers":["email"]}'::jsonb),
                    COALESCE(v_auth_row.raw_user_meta_data, '{}'::jsonb),
                    COALESCE(v_auth_row.created_at, NOW()),
                    NOW(),
                    '', '', '', ''
                )
                ON CONFLICT (id) DO NOTHING;

                INSERT INTO auth.identities (
                    id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at
                ) VALUES (
                    gen_random_uuid(),
                    v_auth_row.id,
                    jsonb_build_object('sub', v_auth_row.id::text, 'email', v_auth_row.email),
                    'email',
                    v_auth_row.id::text,
                    NOW(),
                    NOW(),
                    NOW()
                )
                ON CONFLICT DO NOTHING;
            END IF;
        END IF;
    END LOOP;

    -- Also handle any snapshot users whose auth_snapshot entry was absent
    FOR v_auth_row IN
        SELECT
            (elem->>'id')::uuid AS id,
            elem->>'email' AS email,
            elem->>'full_name' AS full_name,
            elem->>'role' AS role,
            COALESCE(NULLIF(elem->>'initial_password', ''), 'Restored2026!') AS init_pwd
        FROM jsonb_array_elements(COALESCE(v_data->'users', '[]'::jsonb)) elem
        WHERE (elem->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    LOOP
        IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_auth_row.id)
           AND NOT EXISTS (SELECT 1 FROM auth.users WHERE LOWER(email) = LOWER(v_auth_row.email))
        THEN
            INSERT INTO auth.users (
                instance_id, id, aud, role, email, encrypted_password,
                email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                created_at, updated_at, confirmation_token, recovery_token, email_change_token_new, email_change
            ) VALUES (
                '00000000-0000-0000-0000-000000000000',
                v_auth_row.id,
                'authenticated',
                'authenticated',
                v_auth_row.email,
                extensions.crypt(v_auth_row.init_pwd, extensions.gen_salt('bf')),
                NOW(),
                '{"provider":"email","providers":["email"]}'::jsonb,
                jsonb_build_object('role', v_auth_row.role, 'full_name', v_auth_row.full_name, 'school_id', v_school_id),
                NOW(),
                NOW(),
                '', '', '', ''
            )
            ON CONFLICT (id) DO NOTHING;

            INSERT INTO auth.identities (
                id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at
            ) VALUES (
                gen_random_uuid(),
                v_auth_row.id,
                jsonb_build_object('sub', v_auth_row.id::text, 'email', v_auth_row.email),
                'email',
                v_auth_row.id::text,
                NOW(),
                NOW(),
                NOW()
            )
            ON CONFLICT DO NOTHING;
        END IF;
    END LOOP;

    -- 3. Prune rows created AFTER snapshot inside THIS school (children -> parents order)
    PERFORM public._backup_prune_post_snapshot('student_seen_items', v_school_id, public._backup_json_ids(v_data->'student_seen_items'), v_scope_user_ids, 'student_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('suggestion_replies', v_school_id, public._backup_json_ids(v_data->'suggestion_replies'), v_scope_sug_ids, 'suggestion_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('suggestion_attachments', v_school_id, public._backup_json_ids(v_data->'suggestion_attachments'), v_scope_sug_ids, 'suggestion_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('suggestions', v_school_id, v_keep_sug_ids, NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('announcement_attachments', v_school_id, public._backup_json_ids(v_data->'announcement_attachments'), v_scope_ann_ids, 'announcement_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('announcements_student', v_school_id, public._backup_json_ids(v_data->'announcements_student'), v_scope_user_ids, 'student_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('announcements_class', v_school_id, public._backup_json_ids(v_data->'announcements_class'), v_scope_class_ids, 'class_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('announcements_global', v_school_id, public._backup_json_ids(v_data->'announcements_global'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('announcements', v_school_id, v_keep_ann_ids, NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('documents', v_school_id, public._backup_json_ids(v_data->'documents'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('password_reset_requests', v_school_id, public._backup_json_ids(v_data->'password_reset_requests'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('grade_components', v_school_id, public._backup_json_ids(v_data->'grade_components'), v_scope_grade_ids, 'grade_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('grades', v_school_id, v_keep_grade_ids, NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('absence_records', v_school_id, public._backup_json_ids(v_data->'absence_records'), v_scope_user_ids, 'user_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('absences', v_school_id, public._backup_json_ids(v_data->'absences'), v_scope_user_ids, 'student_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('payments', v_school_id, public._backup_json_ids(v_data->'payments'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('payment_plans', v_school_id, public._backup_json_ids(v_data->'payment_plans'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('payment_pricing', v_school_id, public._backup_json_ids(v_data->'payment_pricing'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('timetable_slots', v_school_id, public._backup_json_ids(v_data->'timetable_slots'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('subject_offerings', v_school_id, public._backup_json_ids(v_data->'subject_offerings'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('teacher_assignments', v_school_id, public._backup_json_ids(v_data->'teacher_assignments'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('enrollments', v_school_id, public._backup_json_ids(v_data->'enrollments'), v_scope_class_ids, 'class_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('user_permissions', v_school_id, public._backup_json_ids(v_data->'user_permissions'), v_scope_user_ids, 'user_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('manager_permissions', v_school_id, public._backup_json_ids(v_data->'manager_permissions'), v_scope_user_ids, 'user_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('groups', v_school_id, public._backup_json_ids(v_data->'groups'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('classes', v_school_id, v_keep_class_ids, NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('subject_exam_config', v_school_id, public._backup_json_ids(v_data->'subject_exam_config'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('curriculum', v_school_id, public._backup_json_ids(v_data->'curriculum'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('subjects', v_school_id, public._backup_json_ids(v_data->'subjects'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('rooms', v_school_id, public._backup_json_ids(v_data->'rooms'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('floors', v_school_id, public._backup_json_ids(v_data->'floors'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('buildings', v_school_id, public._backup_json_ids(v_data->'buildings'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('exam_periods', v_school_id, public._backup_json_ids(v_data->'exam_periods'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('vacation_periods', v_school_id, public._backup_json_ids(v_data->'vacation_periods'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('semesters', v_school_id, public._backup_json_ids(v_data->'semesters'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('academic_years', v_school_id, public._backup_json_ids(v_data->'academic_years'), NULL, 'school_id', v_caller_uid);
    PERFORM public._backup_prune_post_snapshot('users', v_school_id, v_keep_user_ids, NULL, 'school_id', v_caller_uid);

    -- 4. Upsert ALL snapshot data in Parent -> Child topological order
    v_n := public._backup_upsert_table('schools', v_data->'schools'); v_counts := v_counts || jsonb_build_object('schools', v_n);
    v_n := public._backup_upsert_table('academic_years', v_data->'academic_years'); v_counts := v_counts || jsonb_build_object('academic_years', v_n);
    v_n := public._backup_upsert_table('semesters', v_data->'semesters'); v_counts := v_counts || jsonb_build_object('semesters', v_n);
    v_n := public._backup_upsert_table('vacation_periods', v_data->'vacation_periods'); v_counts := v_counts || jsonb_build_object('vacation_periods', v_n);
    v_n := public._backup_upsert_table('exam_periods', v_data->'exam_periods'); v_counts := v_counts || jsonb_build_object('exam_periods', v_n);
    v_n := public._backup_upsert_table('buildings', v_data->'buildings'); v_counts := v_counts || jsonb_build_object('buildings', v_n);
    v_n := public._backup_upsert_table('floors', v_data->'floors'); v_counts := v_counts || jsonb_build_object('floors', v_n);
    v_n := public._backup_upsert_table('rooms', v_data->'rooms'); v_counts := v_counts || jsonb_build_object('rooms', v_n);
    v_n := public._backup_upsert_table('subjects', v_data->'subjects'); v_counts := v_counts || jsonb_build_object('subjects', v_n);
    v_n := public._backup_upsert_table('users', v_data->'users'); v_counts := v_counts || jsonb_build_object('users', v_n);
    v_n := public._backup_upsert_table('classes', v_data->'classes'); v_counts := v_counts || jsonb_build_object('classes', v_n);
    v_n := public._backup_upsert_table('groups', v_data->'groups'); v_counts := v_counts || jsonb_build_object('groups', v_n);
    v_n := public._backup_upsert_table('curriculum', v_data->'curriculum'); v_counts := v_counts || jsonb_build_object('curriculum', v_n);
    v_n := public._backup_upsert_table('subject_exam_config', v_data->'subject_exam_config'); v_counts := v_counts || jsonb_build_object('subject_exam_config', v_n);
    v_n := public._backup_upsert_table('enrollments', v_data->'enrollments'); v_counts := v_counts || jsonb_build_object('enrollments', v_n);
    v_n := public._backup_upsert_table('teacher_assignments', v_data->'teacher_assignments'); v_counts := v_counts || jsonb_build_object('teacher_assignments', v_n);
    v_n := public._backup_upsert_table('subject_offerings', v_data->'subject_offerings'); v_counts := v_counts || jsonb_build_object('subject_offerings', v_n);
    v_n := public._backup_upsert_table('timetable_slots', v_data->'timetable_slots'); v_counts := v_counts || jsonb_build_object('timetable_slots', v_n);
    v_n := public._backup_upsert_table('absences', v_data->'absences'); v_counts := v_counts || jsonb_build_object('absences', v_n);
    v_n := public._backup_upsert_table('absence_records', v_data->'absence_records'); v_counts := v_counts || jsonb_build_object('absence_records', v_n);
    v_n := public._backup_upsert_table('grades', v_data->'grades'); v_counts := v_counts || jsonb_build_object('grades', v_n);
    v_n := public._backup_upsert_table('grade_components', v_data->'grade_components'); v_counts := v_counts || jsonb_build_object('grade_components', v_n);
    v_n := public._backup_upsert_table('payment_plans', v_data->'payment_plans'); v_counts := v_counts || jsonb_build_object('payment_plans', v_n);
    v_n := public._backup_upsert_table('payment_pricing', v_data->'payment_pricing'); v_counts := v_counts || jsonb_build_object('payment_pricing', v_n);
    v_n := public._backup_upsert_table('payments', v_data->'payments'); v_counts := v_counts || jsonb_build_object('payments', v_n);
    v_n := public._backup_upsert_table('announcements', v_data->'announcements'); v_counts := v_counts || jsonb_build_object('announcements', v_n);
    v_n := public._backup_upsert_table('announcements_global', v_data->'announcements_global'); v_counts := v_counts || jsonb_build_object('announcements_global', v_n);
    v_n := public._backup_upsert_table('announcements_class', v_data->'announcements_class'); v_counts := v_counts || jsonb_build_object('announcements_class', v_n);
    v_n := public._backup_upsert_table('announcements_student', v_data->'announcements_student'); v_counts := v_counts || jsonb_build_object('announcements_student', v_n);
    v_n := public._backup_upsert_table('announcement_attachments', v_data->'announcement_attachments'); v_counts := v_counts || jsonb_build_object('announcement_attachments', v_n);
    v_n := public._backup_upsert_table('documents', v_data->'documents'); v_counts := v_counts || jsonb_build_object('documents', v_n);
    v_n := public._backup_upsert_table('suggestions', v_data->'suggestions'); v_counts := v_counts || jsonb_build_object('suggestions', v_n);
    v_n := public._backup_upsert_table('suggestion_attachments', v_data->'suggestion_attachments'); v_counts := v_counts || jsonb_build_object('suggestion_attachments', v_n);
    v_n := public._backup_upsert_table('suggestion_replies', v_data->'suggestion_replies'); v_counts := v_counts || jsonb_build_object('suggestion_replies', v_n);
    v_n := public._backup_upsert_table('student_seen_items', v_data->'student_seen_items'); v_counts := v_counts || jsonb_build_object('student_seen_items', v_n);
    v_n := public._backup_upsert_table('password_reset_requests', v_data->'password_reset_requests'); v_counts := v_counts || jsonb_build_object('password_reset_requests', v_n);
    v_n := public._backup_upsert_table('user_permissions', v_data->'user_permissions'); v_counts := v_counts || jsonb_build_object('user_permissions', v_n);
    v_n := public._backup_upsert_table('manager_permissions', v_data->'manager_permissions'); v_counts := v_counts || jsonb_build_object('manager_permissions', v_n);

    UPDATE public.school_backups
    SET restored_at = NOW()
    WHERE id = p_backup_id;

    INSERT INTO public.audit_logs (
        school_id, actor_id, actor_role, action, target_table, target_id, new_data
    ) VALUES (
        v_school_id,
        v_caller_uid,
        COALESCE(public.get_user_role(), 'admin'),
        'restore_school_backup',
        'school_backups',
        p_backup_id,
        jsonb_build_object(
            'filename', v_bkp.filename,
            'pre_restore_backup_id', v_pre_restore->'backup'->>'id',
            'restored_counts', v_counts
        )
    );

    RETURN jsonb_build_object(
        'success', true,
        'backup_id', p_backup_id,
        'pre_restore_backup_id', v_pre_restore->'backup'->>'id',
        'restored_counts', v_counts
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_school_backup_snapshot(UUID, TEXT, TEXT, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_school_backups_overview(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_school_backup_config(UUID, BOOLEAN, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_school_backup_payload(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_school_backup(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.run_due_school_backup_for_school(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.run_due_school_backups() TO service_role;
GRANT EXECUTE ON FUNCTION public.restore_school_backup_snapshot(UUID) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. NATIVE SUPABASE SERVER-SIDE SCHEDULED BACKUP JOB (pg_cron if available)
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    v_has_cron BOOLEAN := FALSE;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron'
    ) INTO v_has_cron;

    IF v_has_cron THEN
        CREATE EXTENSION IF NOT EXISTS pg_cron;
        BEGIN
            PERFORM cron.unschedule('taalim_school_auto_backups');
        EXCEPTION WHEN OTHERS THEN
            NULL;
        END;
        PERFORM cron.schedule(
            'taalim_school_auto_backups',
            '0 * * * *',
            'SELECT public.run_due_school_backups();'
        );
        RAISE NOTICE 'pg_cron job taalim_school_auto_backups scheduled hourly.';
    ELSE
        RAISE NOTICE 'pg_cron extension unavailable on this Postgres instance; client/Edge scheduler will execute due backups.';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'pg_cron setup deferred (%). Automated backups will run on dashboard activity / Edge scheduler.', SQLERRM;
END;
$$;
