-- ==============================================================================
-- Migration 069: Ecole Primaire Niveaux, Cycle Alignment & Dashboard Realtime
-- ==============================================================================
-- 1. Expands public.niveaux.cycle constraint to support 'primaire', 'base',
--    and 'secondaire', plus optional description column for Admin UI edits.
-- 2. Seeds the 6 canonical primary levels (1P..6P: 1ere .. 6eme primaire)
--    alongside College (7B..9B) and Lycee (1S..4S), preserving existing UUIDs.
-- 3. Ensures all active filieres (sections) are linked to 2S, 3S, and 4S.
-- 4. Grants active school admins / super admins insert/update/delete RLS on
--    niveaux / sections / niveau_sections for Niveaux management.
-- 5. Adds Tableau de bord tables to supabase_realtime for instant live updates.
-- ==============================================================================

-- 1. Expand public.niveaux schema & cycle constraint
ALTER TABLE public.niveaux ADD COLUMN IF NOT EXISTS description TEXT;

DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'public.niveaux'::regclass
          AND contype = 'c'
          AND pg_get_constraintdef(oid) ILIKE '%cycle%'
    LOOP
        EXECUTE format('ALTER TABLE public.niveaux DROP CONSTRAINT IF EXISTS %I', r.conname);
    END LOOP;
END $$;

ALTER TABLE public.niveaux
    ADD CONSTRAINT niveaux_cycle_check
    CHECK (cycle IN ('primaire', 'base', 'secondaire'));

-- 2. Upsert canonical Tunisian education niveaux (preserving existing UUIDs via ON CONFLICT (code))
INSERT INTO public.niveaux (code, name, name_ar, cycle, has_sections, display_order, is_active)
VALUES
    ('1P', '1ère année primaire', 'السنة الأولى ابتدائي', 'primaire', false, 1, true),
    ('2P', '2ème année primaire', 'السنة الثانية ابتدائي', 'primaire', false, 2, true),
    ('3P', '3ème année primaire', 'السنة الثالثة ابتدائي', 'primaire', false, 3, true),
    ('4P', '4ème année primaire', 'السنة الرابعة ابتدائي', 'primaire', false, 4, true),
    ('5P', '5ème année primaire', 'السنة الخامسة ابتدائي', 'primaire', false, 5, true),
    ('6P', '6ème année primaire', 'السنة السادسة ابتدائي', 'primaire', false, 6, true),
    ('7B', '7ème année de base', 'السنة السابعة أساسي', 'base', false, 7, true),
    ('8B', '8ème année de base', 'السنة الثامنة أساسي', 'base', false, 8, true),
    ('9B', '9ème année de base', 'السنة التاسعة أساسي', 'base', false, 9, true),
    ('1S', '1ère année secondaire', 'السنة الأولى ثانوي', 'secondaire', false, 10, true),
    ('2S', '2ème année secondaire', 'السنة الثانية ثانوي', 'secondaire', true, 11, true),
    ('3S', '3ème année secondaire', 'السنة الثالثة ثانوي', 'secondaire', true, 12, true),
    ('4S', '4ème année (Bac)', 'السنة الرابعة (باكالوريا)', 'secondaire', true, 13, true)
ON CONFLICT (code) DO UPDATE SET
    name = EXCLUDED.name,
    name_ar = EXCLUDED.name_ar,
    cycle = EXCLUDED.cycle,
    has_sections = EXCLUDED.has_sections,
    display_order = EXCLUDED.display_order,
    is_active = true;

-- 3. Ensure all active filieres (sections) are attached to 2S, 3S, and 4S
INSERT INTO public.niveau_sections (niveau_id, section_id, is_active)
SELECT n.id, s.id, true
FROM public.niveaux n
CROSS JOIN public.sections s
WHERE n.code IN ('2S', '3S', '4S')
  AND s.is_active = true
  AND NOT EXISTS (
      SELECT 1
      FROM public.niveau_sections ns
      WHERE ns.niveau_id = n.id
        AND ns.section_id = s.id
  );

-- Reactivate any deactivated 2S/3S/4S links for active sections
UPDATE public.niveau_sections ns
SET is_active = true
FROM public.niveaux n, public.sections s
WHERE ns.niveau_id = n.id
  AND ns.section_id = s.id
  AND n.code IN ('2S', '3S', '4S')
  AND s.is_active = true
  AND ns.is_active IS DISTINCT FROM true;

-- 4. Ensure authenticated school admins / super admins can manage niveaux / sections / niveau_sections
GRANT SELECT, INSERT, UPDATE, DELETE ON public.niveaux TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sections TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.niveau_sections TO authenticated;

DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['niveaux', 'sections', 'niveau_sections'] LOOP
        IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = tbl) THEN
            EXECUTE format('DROP POLICY IF EXISTS "%s_admin_manage" ON public.%I', tbl, tbl);
            EXECUTE format(
                'CREATE POLICY "%s_admin_manage" ON public.%I FOR ALL TO authenticated '
                'USING ((SELECT public.is_super_admin()) OR (SELECT public.is_school_admin())) '
                'WITH CHECK ((SELECT public.is_super_admin()) OR (SELECT public.is_school_admin()))',
                tbl, tbl
            );
        END IF;
    END LOOP;
END $$;

-- 5. Enable Realtime replication for live Admin Tableau de bord updates
DO $$
DECLARE
    tbl TEXT;
    realtime_tables TEXT[] := ARRAY[
        'classes',
        'payments',
        'payment_plans',
        'enrollments',
        'absence_records',
        'timetable_slots',
        'password_reset_requests',
        'niveaux',
        'sections',
        'niveau_sections'
    ];
BEGIN
    FOREACH tbl IN ARRAY realtime_tables LOOP
        IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = tbl) THEN
            EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', tbl);
            IF NOT EXISTS (
                SELECT 1
                FROM pg_publication_tables
                WHERE pubname = 'supabase_realtime'
                  AND schemaname = 'public'
                  AND tablename = tbl
            ) THEN
                EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
            END IF;
        END IF;
    END LOOP;
END $$;
