-- ==============================================================================
-- Migration 068: Bug Reports Canonical Table, Realtime & Backfill
-- ==============================================================================
-- Ensures public.bug_reports exists on hosted Supabase (fixing PGRST205 404),
-- configures InitPlan-optimized RLS + GRANTs + Realtime delivery to Console,
-- and backfills any previous fallback bug reports stored in public.suggestions.
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.bug_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
    school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    student_name TEXT,
    student_code TEXT,
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    category TEXT,
    attachment_urls TEXT[] DEFAULT '{}',
    status TEXT NOT NULL DEFAULT 'open',
    severity TEXT DEFAULT 'medium',
    app_version TEXT,
    device_info JSONB,
    source_suggestion_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Ensure columns exist if table pre-existed with an earlier minimal definition
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES public.users(id) ON DELETE SET NULL;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS student_name TEXT;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS student_code TEXT;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS category TEXT;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS attachment_urls TEXT[] DEFAULT '{}';
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'open';
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS severity TEXT DEFAULT 'medium';
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS app_version TEXT;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS device_info JSONB;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS source_suggestion_id UUID;
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW();
ALTER TABLE public.bug_reports ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE INDEX IF NOT EXISTS idx_bug_reports_school_id ON public.bug_reports(school_id);
CREATE INDEX IF NOT EXISTS idx_bug_reports_created_at ON public.bug_reports(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_bug_reports_status ON public.bug_reports(status);
CREATE INDEX IF NOT EXISTS idx_bug_reports_user_created ON public.bug_reports(user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uidx_bug_reports_source_suggestion
    ON public.bug_reports(source_suggestion_id)
    WHERE source_suggestion_id IS NOT NULL;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.bug_reports TO authenticated;

ALTER TABLE public.bug_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "bug_reports_insert_auth" ON public.bug_reports;
CREATE POLICY "bug_reports_insert_auth" ON public.bug_reports
    FOR INSERT TO authenticated
    WITH CHECK (
        user_id IS NULL
        OR user_id = (SELECT auth.uid())
        OR (SELECT public.is_super_admin())
    );

DROP POLICY IF EXISTS "bug_reports_super_admin_all" ON public.bug_reports;
CREATE POLICY "bug_reports_super_admin_all" ON public.bug_reports
    FOR ALL TO authenticated
    USING ((SELECT public.is_super_admin()))
    WITH CHECK ((SELECT public.is_super_admin()));

DROP POLICY IF EXISTS "bug_reports_user_select_own" ON public.bug_reports;
CREATE POLICY "bug_reports_user_select_own" ON public.bug_reports
    FOR SELECT TO authenticated
    USING (user_id = (SELECT auth.uid()));

-- Ensure Super Admin Console receives live updates when admins/students send reports
ALTER TABLE public.bug_reports REPLICA IDENTITY FULL;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'bug_reports'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.bug_reports;
    END IF;
END $$;

-- Backfill any bug reports previously saved in public.suggestions via client fallback
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_tables
        WHERE schemaname = 'public' AND tablename = 'suggestions'
    ) THEN
        INSERT INTO public.bug_reports (
            user_id,
            school_id,
            student_name,
            student_code,
            title,
            description,
            category,
            attachment_urls,
            status,
            device_info,
            source_suggestion_id,
            created_at,
            updated_at
        )
        SELECT
            s.student_id,
            COALESCE(s.school_id, u.school_id),
            COALESCE(NULLIF(s.student_name, ''), u.full_name, 'Utilisateur'),
            COALESCE(NULLIF(s.student_code, ''), u.student_code),
            COALESCE(NULLIF(s.title, ''), NULLIF(s.subject, ''), 'Signalement'),
            COALESCE(NULLIF(s.body, ''), NULLIF(s.message, ''), ''),
            CASE
                WHEN COALESCE(s.body, s.message, '') ILIKE '%visuel%' THEN 'visual'
                WHEN COALESCE(s.body, s.message, '') ILIKE '%crash%' OR COALESCE(s.body, s.message, '') ILIKE '%blocage%' THEN 'crash'
                WHEN COALESCE(s.body, s.message, '') ILIKE '%fonctionnel%' THEN 'functional'
                ELSE 'other'
            END,
            COALESCE(
                (
                    SELECT array_agg(DISTINCT url)
                    FROM (
                        SELECT s.attachment_url AS url
                        WHERE s.attachment_url IS NOT NULL AND length(trim(s.attachment_url)) > 0
                        UNION ALL
                        SELECT sa.file_url AS url
                        FROM public.suggestion_attachments sa
                        WHERE sa.suggestion_id = s.id
                          AND sa.file_url IS NOT NULL
                          AND length(trim(sa.file_url)) > 0
                    ) urls
                ),
                '{}'::TEXT[]
            ),
            CASE LOWER(COALESCE(s.status::TEXT, 'sent'))
                WHEN 'replied' THEN 'resolved'
                WHEN 'read' THEN 'in_progress'
                WHEN 'resolved' THEN 'resolved'
                WHEN 'closed' THEN 'closed'
                WHEN 'in_progress' THEN 'in_progress'
                ELSE 'open'
            END,
            jsonb_build_object(
                'source',
                CASE
                    WHEN UPPER(COALESCE(s.student_code, '')) LIKE 'ADMIN%'
                      OR LOWER(COALESCE(u.role::TEXT, '')) IN ('admin', 'owner', 'staff', 'super_admin')
                      OR COALESCE(s.body, s.message, '') ILIKE '%BUG REPORT ADMIN%'
                    THEN 'admin_dashboard'
                    ELSE 'student_app'
                END,
                'role', COALESCE(u.role::TEXT, 'user'),
                'reporter_email', u.email,
                'reporter_phone', u.phone,
                'backfilled_from_suggestions', true
            ),
            s.id,
            COALESCE(s.created_at, NOW()),
            COALESCE(s.updated_at, s.created_at, NOW())
        FROM public.suggestions s
        LEFT JOIN public.users u ON u.id = s.student_id
        WHERE LOWER(COALESCE(s.suggestion_type, '')) IN ('bug_report', 'bug')
           OR COALESCE(s.message, '') ILIKE '[BUG REPORT%'
           OR COALESCE(s.body, '') ILIKE '[BUG REPORT%'
        ON CONFLICT (source_suggestion_id) WHERE source_suggestion_id IS NOT NULL DO NOTHING;
    END IF;
END $$;
