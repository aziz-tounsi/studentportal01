-- ==============================================================================
-- Migration 075: Per-School app_settings Tenant Keying & Contact/Social Visibility
-- ==============================================================================
-- Fixes legacy global UNIQUE(key) on public.app_settings so each school has its
-- own scoped `contact_info` JSONB row (coordinates + social links + per-field
-- visibility switches shown/hidden in the student mobile app).
-- ==============================================================================

DO $$
DECLARE
  v_constraint_name TEXT;
  v_pk_name TEXT;
  v_has_id BOOLEAN;
  v_default_school_id UUID;
BEGIN
  -- 1. Create table if somehow absent
  CREATE TABLE IF NOT EXISTS public.app_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    key TEXT NOT NULL,
    value JSONB NOT NULL DEFAULT '{}'::jsonb,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
  );

  -- 2. Ensure columns exist
  ALTER TABLE public.app_settings
    ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS description TEXT,
    ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'app_settings' AND column_name = 'id'
  ) INTO v_has_id;

  IF NOT v_has_id THEN
    SELECT conname INTO v_pk_name
    FROM pg_constraint
    WHERE conrelid = 'public.app_settings'::regclass AND contype = 'p'
    LIMIT 1;
    IF v_pk_name IS NOT NULL THEN
      EXECUTE format('ALTER TABLE public.app_settings DROP CONSTRAINT %I', v_pk_name);
    END IF;
    ALTER TABLE public.app_settings ADD COLUMN id UUID DEFAULT gen_random_uuid() NOT NULL;
    ALTER TABLE public.app_settings ADD CONSTRAINT app_settings_pkey PRIMARY KEY (id);
  END IF;

  -- 3. Drop legacy single-column UNIQUE constraint on `key` alone (allows multi-school rows)
  FOR v_constraint_name IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
    WHERE c.conrelid = 'public.app_settings'::regclass
      AND c.contype IN ('u', 'p')
    GROUP BY c.conname, c.contype
    HAVING array_agg(a.attname::text) = ARRAY['key']
  LOOP
    EXECUTE format('ALTER TABLE public.app_settings DROP CONSTRAINT IF EXISTS %I', v_constraint_name);
  END LOOP;

  DROP INDEX IF EXISTS public.app_settings_key_key;
  DROP INDEX IF EXISTS public.idx_app_settings_key;

  -- 4. Backfill orphan school_id ONLY if exactly one active school exists and no row exists for it
  SELECT id INTO v_default_school_id
  FROM public.schools
  WHERE is_active = true
  ORDER BY created_at ASC
  LIMIT 1;

  IF v_default_school_id IS NOT NULL AND (SELECT COUNT(*) FROM public.schools WHERE is_active = true) = 1 THEN
    UPDATE public.app_settings a
    SET school_id = v_default_school_id
    WHERE a.school_id IS NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.app_settings b
        WHERE b.school_id = v_default_school_id AND b.key = a.key
      );
  END IF;

  -- 5. Enforce per-school uniqueness cleanly
  CREATE UNIQUE INDEX IF NOT EXISTS idx_app_settings_school_key
    ON public.app_settings (school_id, key)
    WHERE school_id IS NOT NULL;

  CREATE UNIQUE INDEX IF NOT EXISTS idx_app_settings_global_key
    ON public.app_settings (key)
    WHERE school_id IS NULL;
END $$;

ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "app_settings_select_tenant" ON public.app_settings;
CREATE POLICY "app_settings_select_tenant" ON public.app_settings
  FOR SELECT TO authenticated
  USING (
    school_id = (SELECT public.get_user_school_id())
    OR (SELECT public.is_super_admin())
  );

DROP POLICY IF EXISTS "app_settings_manage_tenant" ON public.app_settings;
CREATE POLICY "app_settings_manage_tenant" ON public.app_settings
  FOR ALL TO authenticated
  USING (
    ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  )
  WITH CHECK (
    ((SELECT public.is_school_admin()) AND school_id = (SELECT public.get_user_school_id()))
    OR (SELECT public.is_super_admin())
  );
