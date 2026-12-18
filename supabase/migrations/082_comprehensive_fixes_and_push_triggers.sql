-- ==============================================================================
-- Migration 082: Comprehensive Fixes & Push Triggers
-- ==============================================================================
-- Fixes:
--   1. Classes automatic shortcut column (`short_name`) + derivation helper & trigger.
--   2. `grade_components` exam_type metadata (`exam_type_id`, `exam_type_code`,
--      `display_name`), auto-sync from `curriculum.exam_types` to
--      `subject_offerings` & `grade_components`, and updated
--      `get_results_for_student_semester` RPC with `curriculum` fallback.
--   3. `documents.attachments` JSONB array + deduplication/merge of legacy
--      `(1/N)` multi-file batches into single document rows.
--   4. Multi-channel server push triggers (`fn_dispatch_push_notification`) for:
--      - `documents` (with `[Students: ...]` multi-recipient & `[Group: ...]` support)
--      - `payments` (`paid` & `overdue` notifications)
--      - `timetable_slots` (create/update/delete, deduplicated per class / 10s)
--      - `grades` (material + exam component grade saved notifications)
--   5. `process_due_overdue_payments()` + `pg_cron` job (`talim_overdue_payments_check`).
--   6. Enable `supabase_realtime` for `payments`, `payment_plans`,
--      `timetable_slots`, `grades`, and `grade_components`.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Automatic Class Shortcut (`classes.short_name`)
-- ------------------------------------------------------------------------------
ALTER TABLE public.classes
  ADD COLUMN IF NOT EXISTS short_name TEXT;

CREATE OR REPLACE FUNCTION public.derive_class_shortcut(
  p_name TEXT,
  p_niveau_code TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_clean TEXT;
  v_norm TEXT;
  v_tokens TEXT[];
  v_token TEXT;
  v_grade_part TEXT := '';
  v_rest_parts TEXT[] := ARRAY[]::TEXT[];
  v_word TEXT;
  v_res TEXT;
BEGIN
  v_clean := trim(COALESCE(p_name, ''));
  IF v_clean = '' THEN
    RETURN COALESCE(NULLIF(trim(COALESCE(p_niveau_code, '')), ''), 'CLS');
  END IF;

  -- Strip diacritics lightly and uppercase for classification
  v_norm := translate(
    upper(v_clean),
    'ÉÈÊËÀÂÄÔÖÙÛÜÎÏÇ',
    'EEEEAAAOOOUUIIC'
  );

  -- Preserve already short code-style names like "2S-SI-1", "7B-1", "4P-A"
  IF length(v_norm) <= 8
     AND v_norm !~ '(ERE|EME|ANNEE|PRIMAIRE|BASE|COLLEGE|LYCEE|GROUPE|CLASSE)'
     AND position(' ' IN v_norm) = 0 THEN
    RETURN v_norm;
  END IF;

  v_tokens := regexp_split_to_array(v_norm, '[\s\-_/]+');

  FOREACH v_token IN ARRAY v_tokens LOOP
    v_word := trim(v_token);
    IF v_word = '' THEN
      CONTINUE;
    END IF;

    -- Skip filler words
    IF v_word IN ('ANNEE', 'DE', 'DU', 'DES', 'LA', 'LE', 'LES', 'EN', 'ET', 'CLASSE', 'GROUPE', 'GRP', 'SECTION') THEN
      CONTINUE;
    END IF;

    -- Ordinal number ("1ERE", "2EME", "4EME", "6EME", "7EME", "1", "2")
    IF v_word ~ '^[0-9]+(ERE|EME|ER|E)?$' AND v_grade_part = '' THEN
      v_grade_part := regexp_replace(v_word, '[^0-9]', '', 'g');
      CONTINUE;
    END IF;

    IF v_word IN ('PRIMAIRE', 'PRIM') THEN
      IF v_grade_part ~ '^[0-9]+$' THEN
        v_grade_part := v_grade_part || 'P';
      ELSE
        v_rest_parts := array_append(v_rest_parts, 'P');
      END IF;
      CONTINUE;
    END IF;

    IF v_word IN ('BASE') THEN
      IF v_grade_part ~ '^[0-9]+$' THEN
        v_grade_part := v_grade_part || 'B';
      ELSE
        v_rest_parts := array_append(v_rest_parts, 'B');
      END IF;
      CONTINUE;
    END IF;

    IF v_word IN ('COLLEGE', 'COL') THEN
      IF v_grade_part ~ '^[0-9]+$' THEN
        v_grade_part := v_grade_part || 'C';
      ELSE
        v_rest_parts := array_append(v_rest_parts, 'C');
      END IF;
      CONTINUE;
    END IF;

    IF v_word IN ('LYCEE', 'SECONDAIRE', 'SEC') THEN
      IF v_grade_part ~ '^[0-9]+$' THEN
        v_grade_part := v_grade_part || 'S';
      ELSE
        v_rest_parts := array_append(v_rest_parts, 'S');
      END IF;
      CONTINUE;
    END IF;

    IF length(v_word) <= 3 THEN
      v_rest_parts := array_append(v_rest_parts, v_word);
    ELSE
      v_rest_parts := array_append(v_rest_parts, left(v_word, 3));
    END IF;
  END LOOP;

  -- Clean up e.g. "4" + ["LYN"] -> "4-LYN"
  IF v_grade_part <> '' AND COALESCE(array_length(v_rest_parts, 1), 0) > 0 THEN
    v_res := v_grade_part || '-' || array_to_string(v_rest_parts, '-');
  ELSIF v_grade_part <> '' THEN
    IF NULLIF(trim(COALESCE(p_niveau_code, '')), '') IS NOT NULL
       AND length(v_grade_part) = 1 THEN
      v_res := upper(trim(p_niveau_code));
    ELSE
      v_res := v_grade_part;
    END IF;
  ELSIF COALESCE(array_length(v_rest_parts, 1), 0) > 0 THEN
    v_res := array_to_string(v_rest_parts, '-');
  ELSE
    v_res := left(regexp_replace(v_norm, '[^A-Z0-9]', '', 'g'), 6);
  END IF;

  IF length(v_res) > 10 THEN
    v_res := left(v_res, 10);
  END IF;

  RETURN COALESCE(NULLIF(v_res, ''), 'CLS');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_classes_auto_short_name()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_niveau_code TEXT;
  v_base_short TEXT;
  v_candidate TEXT;
  v_idx INT := 1;
BEGIN
  IF NEW.niveau_id IS NOT NULL THEN
    SELECT code INTO v_niveau_code
    FROM public.niveaux
    WHERE id = NEW.niveau_id
    LIMIT 1;
  END IF;

  IF TG_OP = 'INSERT'
     OR NEW.name IS DISTINCT FROM OLD.name
     OR NEW.short_name IS NULL
     OR trim(NEW.short_name) = '' THEN
    v_base_short := public.derive_class_shortcut(NEW.name, v_niveau_code);
    v_candidate := v_base_short;

    WHILE EXISTS (
      SELECT 1 FROM public.classes c
      WHERE c.school_id = NEW.school_id
        AND c.id IS DISTINCT FROM NEW.id
        AND upper(COALESCE(c.short_name, '')) = upper(v_candidate)
    ) LOOP
      v_idx := v_idx + 1;
      v_candidate := left(v_base_short, 8) || v_idx::TEXT;
    END LOOP;

    NEW.short_name := v_candidate;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_01_classes_auto_short_name ON public.classes;
CREATE TRIGGER trg_01_classes_auto_short_name
  BEFORE INSERT OR UPDATE OF name, niveau_id ON public.classes
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_classes_auto_short_name();

-- Backfill short_name for all existing classes cleanly
DO $$
DECLARE
  r RECORD;
  v_short TEXT;
  v_idx INT;
  v_candidate TEXT;
BEGIN
  PERFORM set_config('app.bypass_privilege_check', 'on', true);
  FOR r IN
    SELECT c.id, c.school_id, c.name, n.code AS niveau_code
    FROM public.classes c
    LEFT JOIN public.niveaux n ON n.id = c.niveau_id
    ORDER BY c.school_id, c.created_at, c.name
  LOOP
    v_short := public.derive_class_shortcut(r.name, r.niveau_code);
    v_candidate := v_short;
    v_idx := 1;
    WHILE EXISTS (
      SELECT 1 FROM public.classes c2
      WHERE c2.school_id = r.school_id
        AND c2.id <> r.id
        AND upper(COALESCE(c2.short_name, '')) = upper(v_candidate)
    ) LOOP
      v_idx := v_idx + 1;
      v_candidate := left(v_short, 8) || v_idx::TEXT;
    END LOOP;
    UPDATE public.classes SET short_name = v_candidate WHERE id = r.id;
  END LOOP;
END $$;

-- ------------------------------------------------------------------------------
-- 2. Grade Components + Curriculum Exam Types Sync + Student Results RPC
-- ------------------------------------------------------------------------------
ALTER TABLE public.grade_components
  ADD COLUMN IF NOT EXISTS exam_type_id UUID REFERENCES public.exam_types(id) ON DELETE SET NULL;

ALTER TABLE public.grade_components
  ADD COLUMN IF NOT EXISTS exam_type_code TEXT;

ALTER TABLE public.grade_components
  ADD COLUMN IF NOT EXISTS display_name TEXT;

CREATE INDEX IF NOT EXISTS idx_grade_components_exam_type_id
  ON public.grade_components(exam_type_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_grade_components_offering_exam_code
  ON public.grade_components(subject_offering_id, upper(exam_type_code))
  WHERE exam_type_code IS NOT NULL;

CREATE OR REPLACE FUNCTION public.map_exam_code_to_grade_component_type(p_code TEXT)
RETURNS public.grade_component_type
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_upper TEXT := upper(trim(COALESCE(p_code, '')));
BEGIN
  IF v_upper = '' THEN
    RETURN 'EXAMEN'::public.grade_component_type;
  ELSIF v_upper LIKE '%ORAL%' THEN
    RETURN 'ORALE'::public.grade_component_type;
  ELSIF v_upper IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE') THEN
    RETURN 'CC'::public.grade_component_type;
  ELSIF v_upper IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE') THEN
    RETURN 'SYNTHESE'::public.grade_component_type;
  ELSIF v_upper IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB') THEN
    RETURN 'TP'::public.grade_component_type;
  ELSE
    RETURN 'EXAMEN'::public.grade_component_type;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.sync_curriculum_exam_types_to_offerings(
  p_school_id UUID DEFAULT NULL,
  p_subject_id UUID DEFAULT NULL,
  p_niveau_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role TEXT := COALESCE(NULLIF(current_setting('role', true), ''), current_user);
  v_user_school UUID;
  v_cur RECORD;
  v_cls RECORD;
  v_sem RECORD;
  v_offering_id UUID;
  v_code TEXT;
  v_upper_code TEXT;
  v_et RECORD;
  v_total_exams INT;
  v_weight NUMERIC;
  v_has_graded BOOLEAN;
  v_offerings_synced INT := 0;
  v_components_inserted INT := 0;
  v_components_removed INT := 0;
  v_clean_codes TEXT[];
BEGIN
  -- Security authorization check
  IF v_role NOT IN ('postgres', 'supabase_admin', 'service_role')
     AND auth.role() <> 'service_role'
     AND NOT public.is_super_admin() THEN
    v_user_school := public.get_user_school_id();
    IF v_user_school IS NULL OR (p_school_id IS NOT NULL AND p_school_id IS DISTINCT FROM v_user_school) THEN
      RAISE EXCEPTION 'P0003: Cross-tenant curriculum sync forbidden' USING ERRCODE = 'P0003';
    END IF;
    p_school_id := v_user_school;
  END IF;

  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  FOR v_cur IN
    SELECT cur.id, cur.school_id, cur.niveau_id, cur.section_id,
           cur.subject_id, cur.coefficient, cur.exam_types
    FROM public.curriculum cur
    WHERE cur.is_active = true
      AND (p_school_id IS NULL OR cur.school_id = p_school_id)
      AND (p_subject_id IS NULL OR cur.subject_id = p_subject_id)
      AND (p_niveau_id IS NULL OR cur.niveau_id = p_niveau_id)
  LOOP
    -- Deduplicate & normalize exam codes preserving selection order
    SELECT COALESCE(array_agg(code ORDER BY ord), ARRAY[]::TEXT[])
    INTO v_clean_codes
    FROM (
      SELECT
        upper(trim(x)) AS code,
        MIN(ord) AS ord
      FROM unnest(COALESCE(v_cur.exam_types, ARRAY[]::TEXT[])) WITH ORDINALITY AS t(x, ord)
      WHERE trim(COALESCE(x, '')) <> ''
      GROUP BY upper(trim(x))
    ) dedup;

    v_total_exams := COALESCE(array_length(v_clean_codes, 1), 0);

    -- Ensure offerings exist for every matching class & current-year semester
    FOR v_cls IN
      SELECT cl.id, cl.section_id
      FROM public.classes cl
      WHERE cl.school_id = v_cur.school_id
        AND cl.niveau_id = v_cur.niveau_id
        AND COALESCE(cl.is_active, true) = true
        AND (
          v_cur.section_id IS NULL
          OR cl.section_id = v_cur.section_id
        )
    LOOP
      FOR v_sem IN
        SELECT sem.id
        FROM public.semesters sem
        JOIN public.academic_years ay ON ay.id = sem.academic_year_id
        WHERE sem.school_id = v_cur.school_id
          AND ay.school_id = v_cur.school_id
          AND ay.id = (
            SELECT ay2.id
            FROM public.academic_years ay2
            WHERE ay2.school_id = v_cur.school_id
            ORDER BY COALESCE(ay2.is_current, false) DESC, ay2.start_date DESC NULLS LAST, ay2.created_at DESC
            LIMIT 1
          )
      LOOP
        INSERT INTO public.subject_offerings (
          semester_id, class_id, subject_id, school_id, coefficient, total_hours, is_active
        ) VALUES (
          v_sem.id, v_cls.id, v_cur.subject_id, v_cur.school_id,
          COALESCE(v_cur.coefficient, 1.0), 42, true
        )
        ON CONFLICT (semester_id, class_id, subject_id) DO UPDATE
          SET is_active = true,
              coefficient = COALESCE(EXCLUDED.coefficient, public.subject_offerings.coefficient);
      END LOOP;
    END LOOP;

    -- Now sync components across ALL active offerings of matching classes in this school
    IF v_total_exams > 0 THEN
      v_weight := ROUND((100.0 / v_total_exams)::NUMERIC, 2);

      FOR v_offering_id IN
        SELECT so.id
        FROM public.subject_offerings so
        JOIN public.classes cl ON cl.id = so.class_id
        WHERE so.school_id = v_cur.school_id
          AND so.subject_id = v_cur.subject_id
          AND cl.niveau_id = v_cur.niveau_id
          AND (v_cur.section_id IS NULL OR cl.section_id = v_cur.section_id)
          AND COALESCE(so.is_active, true) = true
      LOOP
        v_offerings_synced := v_offerings_synced + 1;

        -- Remove obsolete UNGRADED curriculum-synced components unchecked in Matieres
        DELETE FROM public.grade_components gc
        WHERE gc.subject_offering_id = v_offering_id
          AND gc.exam_type_code IS NOT NULL
          AND NOT (upper(gc.exam_type_code) = ANY(v_clean_codes))
          AND NOT EXISTS (
            SELECT 1 FROM public.grades g WHERE g.component_id = gc.id
          );
        GET DIAGNOSTICS v_components_removed = ROW_COUNT;

        -- Check if any grade already exists on this offering before altering weights
        SELECT EXISTS (
          SELECT 1 FROM public.grades g WHERE g.subject_offering_id = v_offering_id
        ) INTO v_has_graded;

        FOREACH v_code IN ARRAY v_clean_codes LOOP
          v_upper_code := upper(trim(v_code));

          SELECT id, code, name, name_ar, name_en
          INTO v_et
          FROM public.exam_types
          WHERE school_id = v_cur.school_id
            AND upper(COALESCE(code, '')) = v_upper_code
          LIMIT 1;

          -- Link existing matching enum row if it lacks exam_type_code
          UPDATE public.grade_components gc
          SET exam_type_code = v_upper_code,
              exam_type_id = COALESCE(gc.exam_type_id, v_et.id),
              display_name = COALESCE(NULLIF(trim(gc.display_name), ''), v_et.name, v_upper_code),
              name_ar = COALESCE(NULLIF(trim(gc.name_ar), ''), v_et.name_ar),
              name_en = COALESCE(NULLIF(trim(gc.name_en), ''), v_et.name_en)
          WHERE gc.subject_offering_id = v_offering_id
            AND gc.exam_type_code IS NULL
            AND (
              upper(gc.name::TEXT) = v_upper_code
              OR (v_et.name IS NOT NULL AND upper(COALESCE(gc.display_name, '')) = upper(v_et.name))
            )
            AND NOT EXISTS (
              SELECT 1 FROM public.grade_components gc2
              WHERE gc2.subject_offering_id = v_offering_id
                AND upper(gc2.exam_type_code) = v_upper_code
            );

          IF NOT EXISTS (
            SELECT 1 FROM public.grade_components gc
            WHERE gc.subject_offering_id = v_offering_id
              AND upper(COALESCE(gc.exam_type_code, gc.name::TEXT)) = v_upper_code
          ) THEN
            INSERT INTO public.grade_components (
              subject_offering_id,
              school_id,
              name,
              weight_percent,
              exam_type_id,
              exam_type_code,
              display_name,
              name_ar,
              name_en
            ) VALUES (
              v_offering_id,
              v_cur.school_id,
              public.map_exam_code_to_grade_component_type(v_upper_code),
              v_weight,
              v_et.id,
              v_upper_code,
              COALESCE(v_et.name, v_upper_code),
              v_et.name_ar,
              v_et.name_en
            );
            v_components_inserted := v_components_inserted + 1;
          END IF;
        END LOOP;

        -- Keep weights cleanly balanced when all components are curriculum-managed & ungraded
        IF NOT v_has_graded AND NOT EXISTS (
          SELECT 1 FROM public.grade_components gc
          WHERE gc.subject_offering_id = v_offering_id
            AND gc.exam_type_code IS NULL
        ) THEN
          UPDATE public.grade_components
          SET weight_percent = v_weight
          WHERE subject_offering_id = v_offering_id;
        END IF;
      END LOOP;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'offerings_synced', v_offerings_synced,
    'components_inserted', v_components_inserted
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.sync_curriculum_exam_types_to_offerings(UUID, UUID, UUID) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.fn_trg_sync_curriculum_offerings()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF COALESCE(NEW.is_active, true) = true THEN
    PERFORM public.sync_curriculum_exam_types_to_offerings(
      NEW.school_id,
      NEW.subject_id,
      NEW.niveau_id
    );
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'fn_trg_sync_curriculum_offerings note: %', SQLERRM;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_curriculum_components ON public.curriculum;
CREATE TRIGGER trg_sync_curriculum_components
  AFTER INSERT OR UPDATE OF exam_types, coefficient, is_active ON public.curriculum
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_trg_sync_curriculum_offerings();

CREATE OR REPLACE FUNCTION public.fn_trg_sync_single_offering_components()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cur RECORD;
  v_code TEXT;
  v_upper TEXT;
  v_et RECORD;
  v_total INT;
  v_weight NUMERIC;
  v_clean TEXT[];
BEGIN
  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  SELECT cur.exam_types INTO v_cur
  FROM public.classes cl
  JOIN public.curriculum cur
    ON cur.school_id = cl.school_id
   AND cur.niveau_id = cl.niveau_id
   AND cur.subject_id = NEW.subject_id
   AND COALESCE(cur.is_active, true) = true
   AND (cur.section_id IS NULL OR cur.section_id = cl.section_id)
  WHERE cl.id = NEW.class_id
  ORDER BY (cur.section_id IS NOT NULL) DESC
  LIMIT 1;

  IF v_cur IS NULL OR COALESCE(array_length(v_cur.exam_types, 1), 0) = 0 THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(array_agg(code ORDER BY ord), ARRAY[]::TEXT[])
  INTO v_clean
  FROM (
    SELECT upper(trim(x)) AS code, MIN(ord) AS ord
    FROM unnest(v_cur.exam_types) WITH ORDINALITY AS t(x, ord)
    WHERE trim(COALESCE(x, '')) <> ''
    GROUP BY upper(trim(x))
  ) s;

  v_total := COALESCE(array_length(v_clean, 1), 0);
  IF v_total = 0 THEN
    RETURN NEW;
  END IF;

  v_weight := ROUND((100.0 / v_total)::NUMERIC, 2);

  FOREACH v_code IN ARRAY v_clean LOOP
    v_upper := upper(trim(v_code));
    SELECT id, code, name, name_ar, name_en
    INTO v_et
    FROM public.exam_types
    WHERE school_id = NEW.school_id
      AND upper(COALESCE(code, '')) = v_upper
    LIMIT 1;

    IF NOT EXISTS (
      SELECT 1 FROM public.grade_components gc
      WHERE gc.subject_offering_id = NEW.id
        AND upper(COALESCE(gc.exam_type_code, gc.name::TEXT)) = v_upper
    ) THEN
      INSERT INTO public.grade_components (
        subject_offering_id, school_id, name, weight_percent,
        exam_type_id, exam_type_code, display_name, name_ar, name_en
      ) VALUES (
        NEW.id, NEW.school_id,
        public.map_exam_code_to_grade_component_type(v_upper),
        v_weight, v_et.id, v_upper,
        COALESCE(v_et.name, v_upper), v_et.name_ar, v_et.name_en
      );
    END IF;
  END LOOP;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'fn_trg_sync_single_offering_components note: %', SQLERRM;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_offering_components ON public.subject_offerings;
CREATE TRIGGER trg_sync_offering_components
  AFTER INSERT ON public.subject_offerings
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_trg_sync_single_offering_components();

-- Update sync_subject_offerings_for_class_semester so manual sync also populates components
CREATE OR REPLACE FUNCTION public.sync_subject_offerings_for_class_semester(
  p_class_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class record;
  v_curriculum record;
  v_created int := 0;
  v_updated int := 0;
  v_existing uuid;
BEGIN
  SELECT c.*, c.school_id, c.niveau_id, c.section_id
  INTO v_class
  FROM public.classes c
  WHERE c.id = p_class_id;

  IF v_class IS NULL THEN
    RETURN jsonb_build_object('error', 'Class not found');
  END IF;

  IF auth.role() <> 'service_role'
     AND NOT public.is_super_admin()
     AND public.get_user_school_id() IS DISTINCT FROM v_class.school_id THEN
    RAISE EXCEPTION 'P0003: Cross-tenant sync forbidden' USING ERRCODE = 'P0003';
  END IF;

  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  FOR v_curriculum IN
    SELECT cur.id, cur.subject_id, cur.coefficient, cur.exam_types
    FROM public.curriculum cur
    WHERE cur.school_id = v_class.school_id
      AND cur.niveau_id = v_class.niveau_id
      AND (
        (v_class.section_id IS NULL AND cur.section_id IS NULL)
        OR cur.section_id = v_class.section_id
      )
      AND cur.is_active = true
  LOOP
    SELECT id INTO v_existing
    FROM public.subject_offerings
    WHERE semester_id = p_semester_id
      AND class_id = p_class_id
      AND subject_id = v_curriculum.subject_id;

    IF v_existing IS NULL THEN
      INSERT INTO public.subject_offerings (
        semester_id, class_id, subject_id, school_id, coefficient, total_hours, is_active
      ) VALUES (
        p_semester_id, p_class_id, v_curriculum.subject_id,
        v_class.school_id, v_curriculum.coefficient, 42, true
      );
      v_created := v_created + 1;
    ELSE
      UPDATE public.subject_offerings
      SET coefficient = v_curriculum.coefficient
      WHERE id = v_existing
        AND coefficient <> v_curriculum.coefficient;
      v_updated := v_updated + 1;
    END IF;
  END LOOP;

  PERFORM public.sync_curriculum_exam_types_to_offerings(
    v_class.school_id, NULL, v_class.niveau_id
  );

  RETURN jsonb_build_object(
    'class_id', p_class_id,
    'semester_id', p_semester_id,
    'created', v_created,
    'updated', v_updated
  );
END $$;

-- Execute backfill sync across existing schools right now
SELECT public.sync_curriculum_exam_types_to_offerings(NULL, NULL, NULL);

-- Update get_results_for_student_semester RPC so display_name / exam_type_code / curriculum fallback work cleanly
CREATE OR REPLACE FUNCTION public.get_results_for_student_semester(
  p_user_id uuid,
  p_semester_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_allowed boolean := false;
  v_enrollment record;
  v_subjects jsonb;
  v_general_avg numeric;
  v_total_coef numeric;
  v_weighted_sum numeric;
BEGIN
  IF v_caller IS NULL OR p_user_id IS NULL OR p_semester_id IS NULL THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  v_allowed := (p_user_id = v_caller)
    OR public.is_super_admin()
    OR (
      public.get_user_role() IN ('admin', 'staff', 'owner', 'teacher')
      AND EXISTS (
        SELECT 1 FROM public.users target_u
        WHERE target_u.id = p_user_id
          AND target_u.school_id = public.get_user_school_id()
      )
    );

  IF NOT v_allowed THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  SELECT e.id, e.class_id, u.school_id, cl.niveau_id, cl.section_id
  INTO v_enrollment
  FROM public.users u
  JOIN public.enrollments e ON e.user_id = u.id
  JOIN public.classes cl ON cl.id = e.class_id
  JOIN public.academic_years ay ON e.academic_year_id = ay.id
  JOIN public.semesters sem ON sem.academic_year_id = ay.id
  WHERE u.id = p_user_id
    AND e.is_active = true
    AND e.school_id = u.school_id
    AND ay.school_id = u.school_id
    AND sem.school_id = u.school_id
    AND sem.id = p_semester_id
  LIMIT 1;

  IF v_enrollment IS NULL THEN
    RETURN jsonb_build_object('subjects', '[]'::jsonb, 'general_average', null);
  END IF;

  SELECT jsonb_agg(subj_data.record ORDER BY subj_data.display_order, subj_data.coefficient DESC, subj_data.subject_name)
  INTO v_subjects
  FROM (
    SELECT
      subj.display_order,
      so.coefficient,
      subj.name AS subject_name,
      jsonb_build_object(
        'subject_offering_id', so.id,
        'subject_code', subj.code,
        'subject_name', subj.name,
        'subject_name_ar', subj.name_ar,
        'subject_name_en', subj.name_en,
        'subject_category', subj.category,
        'coefficient', so.coefficient,
        'components', COALESCE(
          NULLIF((
            SELECT jsonb_agg(jsonb_build_object(
              'component_id', gc.id,
              'component_name', COALESCE(NULLIF(TRIM(gc.display_name), ''), NULLIF(TRIM(gc.exam_type_code), ''), gc.name::TEXT),
              'component_code', COALESCE(NULLIF(TRIM(gc.exam_type_code), ''), gc.name::TEXT),
              'component_name_ar', COALESCE(
                NULLIF(TRIM(gc.name_ar), ''),
                NULLIF(TRIM(et.name_ar), ''),
                (
                  SELECT NULLIF(TRIM(et2.name_ar), '')
                  FROM public.exam_types et2
                  WHERE et2.school_id = v_enrollment.school_id
                    AND et2.is_active = true
                    AND (
                      upper(COALESCE(et2.code, '')) = upper(COALESCE(gc.exam_type_code, gc.name::TEXT))
                      OR (gc.name::TEXT = 'CC' AND upper(COALESCE(et2.code, '')) IN ('CC', 'CONTROLE_CONTINU', 'DC', 'DEVOIR_CONTROLE'))
                      OR (gc.name::TEXT = 'ORALE' AND upper(COALESCE(et2.code, '')) IN ('ORALE', 'ORAL', 'TP_ORAL'))
                      OR (gc.name::TEXT = 'SYNTHESE' AND upper(COALESCE(et2.code, '')) IN ('SYNTHESE', 'DS', 'DEVOIR_SYNTHESE', 'EXAMEN_SYNTHESE'))
                      OR (gc.name::TEXT = 'TP' AND upper(COALESCE(et2.code, '')) IN ('TP', 'TRAVAUX_PRATIQUES', 'LAB'))
                      OR (gc.name::TEXT = 'EXAMEN' AND upper(COALESCE(et2.code, '')) IN ('EXAMEN', 'EXAM', 'FINAL'))
                    )
                  ORDER BY (upper(COALESCE(et2.code, '')) = upper(COALESCE(gc.exam_type_code, gc.name::TEXT))) DESC, et2.id ASC
                  LIMIT 1
                )
              ),
              'component_name_en', COALESCE(
                NULLIF(TRIM(gc.name_en), ''),
                NULLIF(TRIM(et.name_en), '')
              ),
              'weight_percent', gc.weight_percent,
              'grade_value', g.grade_value,
              'status', COALESCE(g.status::text, 'ND')
            ) ORDER BY gc.weight_percent DESC, COALESCE(gc.display_name, gc.exam_type_code, gc.name::text))
            FROM public.grade_components gc
            LEFT JOIN public.exam_types et ON et.id = gc.exam_type_id
            LEFT JOIN public.grades g ON g.component_id = gc.id
              AND g.enrollment_id = v_enrollment.id
            WHERE gc.subject_offering_id = so.id
          ), '[]'::jsonb),
          -- Fallback to curriculum exam_types if no grade_components exist on the offering
          (
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
              'component_id', so.id::TEXT || '_' || t.code,
              'component_name', COALESCE(et3.name, t.code),
              'component_code', t.code,
              'component_name_ar', et3.name_ar,
              'component_name_en', et3.name_en,
              'weight_percent', ROUND((100.0 / GREATEST(array_length(cur.exam_types, 1), 1))::numeric, 2),
              'grade_value', null,
              'status', 'ND'
            ) ORDER BY t.ord), '[]'::jsonb)
            FROM public.curriculum cur,
            LATERAL unnest(cur.exam_types) WITH ORDINALITY AS t(code, ord)
            LEFT JOIN public.exam_types et3
              ON et3.school_id = v_enrollment.school_id
             AND upper(COALESCE(et3.code, '')) = upper(trim(t.code))
            WHERE cur.school_id = v_enrollment.school_id
              AND cur.niveau_id = v_enrollment.niveau_id
              AND (cur.section_id IS NULL OR cur.section_id = v_enrollment.section_id)
              AND cur.subject_id = so.subject_id
              AND cur.is_active = true
          )
        ),
        'average', (
          SELECT CASE
            WHEN SUM(CASE WHEN g.grade_value IS NOT NULL THEN gc.weight_percent ELSE 0 END) > 0
            THEN ROUND(
              SUM(CASE WHEN g.grade_value IS NOT NULL THEN g.grade_value * gc.weight_percent ELSE 0 END) /
              SUM(CASE WHEN g.grade_value IS NOT NULL THEN gc.weight_percent ELSE 0 END), 2
            )
            ELSE NULL
          END
          FROM public.grade_components gc
          LEFT JOIN public.grades g ON g.component_id = gc.id
            AND g.enrollment_id = v_enrollment.id
          WHERE gc.subject_offering_id = so.id
        )
      ) AS record
    FROM public.subject_offerings so
    JOIN public.subjects subj ON so.subject_id = subj.id
    WHERE so.semester_id = p_semester_id
      AND so.class_id = v_enrollment.class_id
      AND so.school_id = v_enrollment.school_id
      AND so.is_active = true
  ) subj_data;

  SELECT
    SUM(CASE WHEN (rec->>'average') IS NOT NULL
        THEN (rec->>'average')::numeric * (rec->>'coefficient')::numeric
        ELSE 0 END),
    SUM(CASE WHEN (rec->>'average') IS NOT NULL
        THEN (rec->>'coefficient')::numeric
        ELSE 0 END)
  INTO v_weighted_sum, v_total_coef
  FROM jsonb_array_elements(COALESCE(v_subjects, '[]'::jsonb)) rec;

  v_general_avg := CASE
    WHEN v_total_coef > 0 THEN ROUND(v_weighted_sum / v_total_coef, 2)
    ELSE NULL
  END;

  RETURN jsonb_build_object(
    'subjects', COALESCE(v_subjects, '[]'::jsonb),
    'general_average', v_general_avg,
    'total_coefficient', v_total_coef
  );
END $function$;

-- ------------------------------------------------------------------------------
-- 3. Multi-File Documents (`documents.attachments`) & Legacy Batch Merge
-- ------------------------------------------------------------------------------
ALTER TABLE public.documents
  ADD COLUMN IF NOT EXISTS attachments JSONB NOT NULL DEFAULT '[]'::jsonb;

DO $$
DECLARE
  v_group RECORD;
  v_primary_id UUID;
  v_attachments JSONB;
BEGIN
  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  -- Populate attachments array for single-file rows missing attachments
  UPDATE public.documents
  SET attachments = jsonb_build_array(
    jsonb_build_object(
      'file_url', file_url,
      'file_name', COALESCE(file_name, title),
      'file_size', file_size,
      'mime_type', mime_type
    )
  )
  WHERE (attachments IS NULL OR jsonb_array_length(attachments) = 0)
    AND file_url IS NOT NULL;

  -- Merge existing (1/N), (2/N) sibling batches created together into one document
  FOR v_group IN
    SELECT
      school_id,
      COALESCE(class_id::TEXT, '') AS class_key,
      category,
      COALESCE(description, '') AS desc_key,
      trim(regexp_replace(title, '\(\d+/\d+\)\s*$', '')) AS base_title,
      date_trunc('minute', created_at) AS minute_bucket,
      COUNT(*) AS cnt
    FROM public.documents
    WHERE title ~ '\(\d+/\d+\)\s*$'
    GROUP BY 1, 2, 3, 4, 5, 6
    HAVING COUNT(*) > 1
  LOOP
    SELECT id INTO v_primary_id
    FROM public.documents
    WHERE school_id = v_group.school_id
      AND COALESCE(class_id::TEXT, '') = v_group.class_key
      AND category = v_group.category
      AND COALESCE(description, '') = v_group.desc_key
      AND trim(regexp_replace(title, '\(\d+/\d+\)\s*$', '')) = v_group.base_title
      AND date_trunc('minute', created_at) = v_group.minute_bucket
    ORDER BY COALESCE(NULLIF(substring(title FROM '\((\d+)/\d+\)\s*$'), ''), '999')::INT ASC, created_at ASC
    LIMIT 1;

    SELECT jsonb_agg(
      jsonb_build_object(
        'file_url', file_url,
        'file_name', COALESCE(file_name, v_group.base_title),
        'file_size', file_size,
        'mime_type', mime_type
      )
      ORDER BY COALESCE(NULLIF(substring(title FROM '\((\d+)/\d+\)\s*$'), ''), '999')::INT ASC, created_at ASC
    )
    INTO v_attachments
    FROM public.documents
    WHERE school_id = v_group.school_id
      AND COALESCE(class_id::TEXT, '') = v_group.class_key
      AND category = v_group.category
      AND COALESCE(description, '') = v_group.desc_key
      AND trim(regexp_replace(title, '\(\d+/\d+\)\s*$', '')) = v_group.base_title
      AND date_trunc('minute', created_at) = v_group.minute_bucket;

    IF v_primary_id IS NOT NULL AND v_attachments IS NOT NULL THEN
      UPDATE public.documents
      SET title = v_group.base_title,
          attachments = v_attachments
      WHERE id = v_primary_id;

      DELETE FROM public.documents
      WHERE school_id = v_group.school_id
        AND COALESCE(class_id::TEXT, '') = v_group.class_key
        AND category = v_group.category
        AND COALESCE(description, '') = v_group.desc_key
        AND trim(regexp_replace(title, '\(\d+/\d+\)\s*$', '')) = v_group.base_title
        AND date_trunc('minute', created_at) = v_group.minute_bucket
        AND id <> v_primary_id;
    END IF;
  END LOOP;
END $$;

-- ------------------------------------------------------------------------------
-- 4. Push Dispatch Function & Triggers (Documents, Payments, Timetable, Grades)
-- ------------------------------------------------------------------------------
ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS overdue_notified_at TIMESTAMPTZ;

CREATE OR REPLACE FUNCTION public.fn_dispatch_push_notification()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, net, vault
AS $$
DECLARE
  v_secret TEXT;
  v_url TEXT;
  v_title TEXT;
  v_body TEXT;
  v_route TEXT;
  v_school_id UUID;
  v_class_id UUID;
  v_target_student_id TEXT;
  v_user_ids JSONB := '[]'::jsonb;
  v_clean_desc TEXT;
  v_clean_title TEXT;
  v_att_count INT;
  v_payload JSONB;
  v_students_tag TEXT;
  v_student_entry TEXT;
  v_sid TEXT;
  v_dedup_key TEXT;
  v_inserted_dedup INT;
  v_ref_rec RECORD;
  v_subject_name TEXT;
  v_comp_label TEXT;
  v_grade_str TEXT;
  v_amount_str TEXT;
BEGIN
  SELECT decrypted_secret INTO v_secret
  FROM vault.decrypted_secrets
  WHERE name = 'push_webhook_secret'
  LIMIT 1;

  IF v_secret IS NULL OR v_secret = '' THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(
    (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'push_edge_url' LIMIT 1),
    'https://cazuauxivrboygehrkij.supabase.co/functions/v1/send-push-notification'
  ) INTO v_url;

  IF TG_TABLE_NAME = 'announcements_global' THEN
    v_title := COALESCE(NULLIF(trim(NEW.title), ''), 'Nouvelle notification');
    v_body := COALESCE(NULLIF(trim(NEW.body), ''), 'Nouvelle notification disponible');
    v_route := '/notifications';
    v_school_id := NEW.school_id;

  ELSIF TG_TABLE_NAME = 'announcements_class' THEN
    v_target_student_id := NULLIF(trim(COALESCE(NEW.payload->>'target_student_id', '')), '');
    v_title := COALESCE(
      NULLIF(trim(NEW.title), ''),
      CASE WHEN v_target_student_id IS NOT NULL THEN 'Nouveau message' ELSE 'Nouveau message de classe' END
    );
    v_body := COALESCE(
      NULLIF(trim(regexp_replace(COALESCE(NEW.body, ''), '^\*\*@[^*]+\*\*\s*', '')), ''),
      'Nouveau message disponible'
    );
    v_route := '/messages';
    v_school_id := NEW.school_id;
    IF v_target_student_id IS NOT NULL THEN
      v_user_ids := jsonb_build_array(v_target_student_id);
    ELSE
      v_class_id := NEW.class_id;
    END IF;

  ELSIF TG_TABLE_NAME = 'documents' THEN
    -- Parse multi-student tag [Students: id1|name;;id2|name] AND legacy [Student: id|name]
    v_students_tag := substring(COALESCE(NEW.description, '') FROM '\[Students:\s*([^\]]+)\]');
    IF v_students_tag IS NOT NULL AND trim(v_students_tag) <> '' THEN
      FOR v_student_entry IN
        SELECT trim(x) FROM unnest(string_to_array(v_students_tag, ';;')) AS x
      LOOP
        v_sid := NULLIF(trim(split_part(v_student_entry, '|', 1)), '');
        IF v_sid IS NOT NULL AND NOT (v_user_ids @> jsonb_build_array(v_sid)) THEN
          v_user_ids := v_user_ids || jsonb_build_array(v_sid);
        END IF;
      END LOOP;
    END IF;

    v_target_student_id := NULLIF(trim(COALESCE(substring(COALESCE(NEW.description, '') FROM '\[Student:\s*([^|\]]+)'), '')), '');
    IF v_target_student_id IS NOT NULL AND NOT (v_user_ids @> jsonb_build_array(v_target_student_id)) THEN
      v_user_ids := v_user_ids || jsonb_build_array(v_target_student_id);
    END IF;

    v_clean_desc := COALESCE(NEW.description, '');
    v_clean_desc := regexp_replace(v_clean_desc, '\[Semestre:\s*\d+\]', '', 'g');
    v_clean_desc := regexp_replace(v_clean_desc, '\[Student:\s*[^\]]+\]', '', 'g');
    v_clean_desc := regexp_replace(v_clean_desc, '\[Students:\s*[^\]]+\]', '', 'g');
    v_clean_desc := regexp_replace(v_clean_desc, '\[Group:\s*[^\]]+\]', '', 'g');
    v_clean_desc := regexp_replace(v_clean_desc, '\[Type:\s*[^\]]+\]', '', 'g');
    v_clean_desc := trim(v_clean_desc);

    v_clean_title := COALESCE(
      NULLIF(trim(regexp_replace(COALESCE(NEW.title, ''), '\s*\(\d+/\d+\)\s*$', '')), ''),
      'Document'
    );
    v_att_count := GREATEST(COALESCE(jsonb_array_length(COALESCE(NEW.attachments, '[]'::jsonb)), 1), 1);

    v_title := 'Nouveau document : ' || v_clean_title;
    v_body := COALESCE(
      NULLIF(v_clean_desc, ''),
      CASE
        WHEN v_att_count > 1 THEN v_att_count::TEXT || ' fichiers partagés.'
        ELSE 'Un nouveau document a été partagé.'
      END
    );
    v_route := '/documents';
    v_school_id := NEW.school_id;
    IF jsonb_array_length(v_user_ids) = 0 THEN
      v_class_id := NEW.class_id;
    END IF;

  ELSIF TG_TABLE_NAME = 'suggestion_replies' THEN
    SELECT s.student_id::text, s.school_id
    INTO v_target_student_id, v_school_id
    FROM public.suggestions s
    WHERE s.id = NEW.suggestion_id
    LIMIT 1;

    IF v_target_student_id IS NULL OR v_target_student_id = '' THEN
      RETURN NEW;
    END IF;

    v_title := 'Réponse à votre suggestion';
    v_body := COALESCE(NULLIF(trim(NEW.message), ''), 'L''administration a répondu à votre suggestion.');
    v_route := '/suggestions';
    v_user_ids := jsonb_build_array(v_target_student_id);

  ELSIF TG_TABLE_NAME = 'payments' THEN
    v_target_student_id := COALESCE(
      NEW.student_id::text,
      (
        SELECT e.user_id::text
        FROM public.payment_plans pp
        JOIN public.enrollments e ON e.id = pp.enrollment_id
        WHERE pp.id = NEW.payment_plan_id
        LIMIT 1
      )
    );
    IF v_target_student_id IS NULL OR v_target_student_id = '' THEN
      RETURN NEW;
    END IF;

    v_school_id := NEW.school_id;
    v_amount_str := trim(to_char(COALESCE(NEW.amount, 0), 'FM9999990.##'));
    v_route := '/mon-solde';
    v_user_ids := jsonb_build_array(v_target_student_id);

    IF NEW.status::TEXT = 'paid'
       AND (TG_OP = 'INSERT' OR OLD.status::TEXT IS DISTINCT FROM 'paid') THEN
      v_title := 'Paiement confirmé';
      v_body := 'Votre échéance de ' || v_amount_str || ' DT a été marquée comme payée.';
    ELSIF NEW.status::TEXT = 'overdue'
       AND (TG_OP = 'INSERT' OR OLD.status::TEXT IS DISTINCT FROM 'overdue') THEN
      v_title := 'Échéance en retard';
      v_body := 'Une échéance de ' || v_amount_str || ' DT est en retard de paiement.';
    ELSE
      RETURN NEW;
    END IF;

  ELSIF TG_TABLE_NAME = 'timetable_slots' THEN
    SELECT so.class_id, so.school_id
    INTO v_class_id, v_school_id
    FROM public.subject_offerings so
    WHERE so.id = COALESCE(NEW.subject_offering_id, OLD.subject_offering_id)
    LIMIT 1;

    IF v_class_id IS NULL THEN
      RETURN COALESCE(NEW, OLD);
    END IF;

    -- Coalesce burst slot edits/imports for a class into 1 notification per 10s
    v_dedup_key := 'tt_class:' || v_class_id::TEXT || ':' || floor(extract(epoch FROM now()) / 10)::TEXT;
    INSERT INTO public.push_dispatch_dedup (dedup_key)
    VALUES (v_dedup_key)
    ON CONFLICT (dedup_key) DO NOTHING;
    GET DIAGNOSTICS v_inserted_dedup = ROW_COUNT;
    IF v_inserted_dedup = 0 THEN
      RETURN COALESCE(NEW, OLD);
    END IF;

    v_title := 'Emploi du temps mis à jour';
    v_body := 'Votre emploi du temps a été mis à jour.';
    v_route := '/emploi';

  ELSIF TG_TABLE_NAME = 'grades' THEN
    IF NEW.grade_value IS NULL THEN
      RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE'
       AND NEW.grade_value IS NOT DISTINCT FROM OLD.grade_value
       AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
      RETURN NEW;
    END IF;

    SELECT
      COALESCE(NEW.student_id, e.user_id)::text AS sid,
      COALESCE(NEW.school_id, so.school_id) AS sch_id,
      COALESCE(subj.name, 'Matière') AS subj_name,
      COALESCE(NULLIF(trim(gc.display_name), ''), NULLIF(trim(gc.exam_type_code), ''), gc.name::TEXT, 'Évaluation') AS comp_name
    INTO v_ref_rec
    FROM public.enrollments e
    JOIN public.subject_offerings so ON so.id = NEW.subject_offering_id
    JOIN public.subjects subj ON subj.id = so.subject_id
    LEFT JOIN public.grade_components gc ON gc.id = NEW.component_id
    WHERE e.id = NEW.enrollment_id
    LIMIT 1;

    IF v_ref_rec IS NULL OR v_ref_rec.sid IS NULL OR v_ref_rec.sid = '' THEN
      RETURN NEW;
    END IF;

    v_school_id := v_ref_rec.sch_id;
    v_subject_name := v_ref_rec.subj_name;
    v_comp_label := v_ref_rec.comp_name;
    v_grade_str := trim(to_char(NEW.grade_value, 'FM999990.##'));

    v_title := 'Nouvelle note publiée';
    v_body := v_subject_name || ' (' || v_comp_label || ') : ' || v_grade_str || '/20';
    v_route := '/resultats';
    v_user_ids := jsonb_build_array(v_ref_rec.sid);

  ELSE
    RETURN COALESCE(NEW, OLD);
  END IF;

  v_payload := jsonb_build_object(
    'title', v_title,
    'body', v_body,
    'route', v_route,
    'userIds', v_user_ids,
    'classId', v_class_id,
    'schoolId', v_school_id,
    'data', jsonb_build_object(
      'table', TG_TABLE_NAME,
      'record_id', COALESCE(NEW.id, OLD.id)::TEXT
    )
  );

  PERFORM net.http_post(
    url := v_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', v_secret
    ),
    body := v_payload
  );

  RETURN COALESCE(NEW, OLD);
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'fn_dispatch_push_notification error: %', SQLERRM;
  RETURN COALESCE(NEW, OLD);
END;
$$;

REVOKE ALL ON FUNCTION public.fn_dispatch_push_notification() FROM PUBLIC, anon, authenticated;

-- Mark ancient demo template school overdue items silently before enabling trg_push_payments
DO $$
BEGIN
  PERFORM set_config('app.bypass_privilege_check', 'on', true);
  UPDATE public.payments
  SET status = 'overdue',
      overdue_notified_at = now()
  WHERE school_id = '11111111-1111-1111-1111-111111111111'
    AND status = 'pending'
    AND due_date < CURRENT_DATE;
END $$;

DROP TRIGGER IF EXISTS trg_push_payments ON public.payments;
CREATE TRIGGER trg_push_payments
  AFTER INSERT OR UPDATE OF status ON public.payments
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_dispatch_push_notification();

DROP TRIGGER IF EXISTS trg_push_timetable_slots ON public.timetable_slots;
CREATE TRIGGER trg_push_timetable_slots
  AFTER INSERT OR UPDATE OR DELETE ON public.timetable_slots
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_dispatch_push_notification();

DROP TRIGGER IF EXISTS trg_push_grades ON public.grades;
CREATE TRIGGER trg_push_grades
  AFTER INSERT OR UPDATE OF grade_value, status ON public.grades
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_dispatch_push_notification();

-- ------------------------------------------------------------------------------
-- 5. Automatic Overdue Payments Transition + Push Cron
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.process_due_overdue_payments()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today DATE := (now() AT TIME ZONE 'Africa/Tunis')::date;
  v_updated INT := 0;
BEGIN
  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  UPDATE public.payments
  SET status = 'overdue',
      overdue_notified_at = now()
  WHERE status = 'pending'
    AND due_date <= v_today
    AND overdue_notified_at IS NULL;

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.process_due_overdue_payments() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_due_overdue_payments() TO service_role;

-- Process currently due pending installments (e.g. Fajr AlBayan 2026-12-01 tranche)
SELECT public.process_due_overdue_payments();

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
      PERFORM cron.unschedule('talim_overdue_payments_check');
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    PERFORM cron.schedule(
      'talim_overdue_payments_check',
      '*/15 * * * *',
      'SELECT public.process_due_overdue_payments();'
    );
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_cron overdue payment setup deferred: %', SQLERRM;
END $$;

-- ------------------------------------------------------------------------------
-- 6. Enable Realtime Publication for Payments, Timetables, Grades & Components
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  v_tbl TEXT;
  v_rt_tables TEXT[] := ARRAY[
    'payments',
    'payment_plans',
    'timetable_slots',
    'grades',
    'grade_components'
  ];
BEGIN
  FOREACH v_tbl IN ARRAY v_rt_tables LOOP
    EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', v_tbl);
    BEGIN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_tbl);
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
  END LOOP;
END $$;
