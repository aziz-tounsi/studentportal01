-- ==============================================================================
-- Seed 07: Ecole Primaire Privee Fajr AlBayan (fajrelbayen@gmail.com)
-- ==============================================================================
-- Replaces existing subjects, curriculum, and exam_types for Fajr AlBayan with
-- the official 1P..6P Tunisian primary school domains ("Majals") as subjects
-- (all coefficient = 1) and their domain contents as exam_types, named in
-- French (name), Arabic (name_ar), and English (name_en).
-- ==============================================================================

BEGIN;

DO $$
DECLARE
    v_school_id UUID;

    -- Niveau IDs (1P..6P)
    v_n1p UUID;
    v_n2p UUID;
    v_n3p UUID;
    v_n4p UUID;
    v_n5p UUID;
    v_n6p UUID;

    -- Subject IDs (Majals)
    v_dom_ar  UUID;
    v_dom_sci UUID;
    v_dom_soc UUID;
    v_dom_fr  UUID;
    v_dom_le  UUID;
BEGIN
    -- 1. Resolve school_id from owner user fajrelbayen@gmail.com
    SELECT school_id INTO v_school_id
    FROM public.users
    WHERE lower(email) = 'fajrelbayen@gmail.com'
      AND school_id IS NOT NULL
    LIMIT 1;

    IF v_school_id IS NULL THEN
        SELECT id INTO v_school_id
        FROM public.schools
        WHERE lower(email) IN ('fajrelbayen@gmail.com', 'fajr.al.bayan.2026@gmail.com')
        LIMIT 1;
    END IF;

    IF v_school_id IS NULL THEN
        RAISE EXCEPTION 'Target school for fajrelbayen@gmail.com not found';
    END IF;

    -- 2. Resolve 1P..6P niveau IDs
    SELECT id INTO v_n1p FROM public.niveaux WHERE code = '1P';
    SELECT id INTO v_n2p FROM public.niveaux WHERE code = '2P';
    SELECT id INTO v_n3p FROM public.niveaux WHERE code = '3P';
    SELECT id INTO v_n4p FROM public.niveaux WHERE code = '4P';
    SELECT id INTO v_n5p FROM public.niveaux WHERE code = '5P';
    SELECT id INTO v_n6p FROM public.niveaux WHERE code = '6P';

    IF v_n1p IS NULL OR v_n2p IS NULL OR v_n3p IS NULL
       OR v_n4p IS NULL OR v_n5p IS NULL OR v_n6p IS NULL THEN
        RAISE EXCEPTION 'Canonical primary niveaux (1P..6P) must exist before seeding';
    END IF;

    -- 3. Drop existing materials, exam configs, curriculum, and exam types for this school
    DELETE FROM public.curriculum WHERE school_id = v_school_id;

    DELETE FROM public.subject_exam_config
    WHERE exam_type_id IN (SELECT id FROM public.exam_types WHERE school_id = v_school_id)
       OR subject_assignment_id IN (
           SELECT sa.id
           FROM public.subject_assignments sa
           JOIN public.subjects s ON s.id = sa.subject_id
           WHERE s.school_id = v_school_id
       );

    DELETE FROM public.subject_assignments
    WHERE subject_id IN (SELECT id FROM public.subjects WHERE school_id = v_school_id);

    DELETE FROM public.subjects WHERE school_id = v_school_id;
    DELETE FROM public.exam_types WHERE school_id = v_school_id;

    -- 4. Seed Materials (Subjects = Majals) in FR, AR, EN
    INSERT INTO public.subjects (school_id, code, name, name_ar, name_en, category, color, display_order, is_active)
    VALUES (
        v_school_id,
        'DOM_AR',
        'Domaine de la Langue Arabe',
        'مجال اللغة العربية',
        'Arabic Language Domain',
        'languages',
        '#2563EB',
        1,
        true
    ) RETURNING id INTO v_dom_ar;

    INSERT INTO public.subjects (school_id, code, name, name_ar, name_en, category, color, display_order, is_active)
    VALUES (
        v_school_id,
        'DOM_SCI',
        'Domaine des Sciences et de la Technologie',
        'مجال العلوم والتكنولوجيا',
        'Sciences and Technology Domain',
        'sciences',
        '#059669',
        2,
        true
    ) RETURNING id INTO v_dom_sci;

    INSERT INTO public.subjects (school_id, code, name, name_ar, name_en, category, color, display_order, is_active)
    VALUES (
        v_school_id,
        'DOM_SOC',
        'Domaine de la Socialisation',
        'مجال التنشئة',
        'Socialization Domain',
        'humanities',
        '#D97706',
        3,
        true
    ) RETURNING id INTO v_dom_soc;

    INSERT INTO public.subjects (school_id, code, name, name_ar, name_en, category, color, display_order, is_active)
    VALUES (
        v_school_id,
        'DOM_FR',
        'Domaine de la Langue Française',
        'مجال اللغة الفرنسية',
        'French Language Domain',
        'languages',
        '#7C3AED',
        4,
        true
    ) RETURNING id INTO v_dom_fr;

    INSERT INTO public.subjects (school_id, code, name, name_ar, name_en, category, color, display_order, is_active)
    VALUES (
        v_school_id,
        'DOM_LE',
        'Domaine des Langues Étrangères',
        'مجال اللغة الأجنبية',
        'Foreign Languages Domain',
        'languages',
        '#EC4899',
        5,
        true
    ) RETURNING id INTO v_dom_le;

    -- 5. Seed Exam Types (Domain contents) in FR, AR, EN
    INSERT INTO public.exam_types (school_id, code, name, name_ar, name_en, description, is_active)
    VALUES
        -- Arabic domain contents (مجال اللغة العربية)
        (v_school_id, 'AR_ORAL',  'Communication orale et récitation',                   'التواصل الشفوي والمحفوظات',                    'Oral Communication & Recitation',                      'مجال اللغة العربية (1P–6P)', true),
        (v_school_id, 'AR_LECT',  'Lecture (Arabe)',                                     'القراءة',                                      'Reading (Arabic)',                                     'مجال اللغة العربية (1P–6P)', true),
        (v_school_id, 'AR_ECRIT', 'Écriture (Calligraphie et Dictée)',                   'الكتابة (الخط والإملاء)',                      'Writing (Calligraphy & Dictation)',                    'مجال اللغة العربية (1P–2P)', true),
        (v_school_id, 'AR_GRAM',  'Grammaire arabe (Orthographe, Syntaxe et Morphologie)','قواعد اللغة (رسم / نحو / صرف)',                'Arabic Grammar (Spelling, Syntax & Morphology)',       'مجال اللغة العربية (3P–6P)', true),
        (v_school_id, 'AR_PROD',  'Production écrite (Arabe)',                           'الإنتاج الكتابي',                              'Written Production (Arabic)',                          'مجال اللغة العربية (1P–6P)', true),

        -- Sciences & Technology domain contents (مجال العلوم والتكنولوجيا)
        (v_school_id, 'MATH',     'Mathématiques',                                       'الرياضيات',                                    'Mathematics',                                          'مجال العلوم والتكنولوجيا (1P–6P)', true),
        (v_school_id, 'EVEIL',    'Éveil scientifique',                                  'الإيقاظ العلمي',                               'Scientific Awakening',                                 'مجال العلوم والتكنولوجيا (1P–6P)', true),
        (v_school_id, 'TECH',     'Éducation technologique',                             'التربية التكنولوجية',                          'Technological Education',                              'مجال العلوم والتكنولوجيا (1P–6P)', true),

        -- Socialization domain contents (مجال التنشئة)
        (v_school_id, 'ISLAM',    'Éducation islamique',                                 'التربية الإسلامية',                            'Islamic Education',                                    'مجال التنشئة - التنشئة الاجتماعية (1P–6P)', true),
        (v_school_id, 'HIST',     'Histoire',                                            'التاريخ',                                      'History',                                              'مجال التنشئة - التنشئة الاجتماعية (5P–6P)', true),
        (v_school_id, 'GEO',      'Géographie',                                          'الجغرافيا',                                    'Geography',                                            'مجال التنشئة - التنشئة الاجتماعية (5P–6P)', true),
        (v_school_id, 'CIV',      'Éducation civique',                                   'التربية المدنية',                              'Civic Education',                                      'مجال التنشئة - التنشئة الاجتماعية (5P–6P)', true),
        (v_school_id, 'ART',      'Éducation artistique',                                'التربية التشكيلية',                            'Visual Arts Education',                                'مجال التنشئة - التنشئة الفنية (1P–6P)', true),
        (v_school_id, 'MUS',      'Éducation musicale',                                  'التربية الموسيقية',                            'Music Education',                                      'مجال التنشئة - التنشئة الفنية (1P–6P)', true),
        (v_school_id, 'EPS',      'Éducation physique',                                  'التربية البدنية',                              'Physical Education',                                   'مجال التنشئة - التنشئة البدنية (1P–6P)', true),

        -- French & Foreign Languages domain contents (مجال اللغة الفرنسية / الأجنبية)
        (v_school_id, 'FR_ORAL',  'Expression orale et récitation',                      'التواصل الشفوي والمحفوظات (الفرنسية)',         'Oral Expression & Recitation (French)',                'مجال اللغة الفرنسية / الأجنبية (3P–6P)', true),
        (v_school_id, 'FR_LECT',  'Lecture (Français)',                                  'القراءة (الفرنسية)',                           'Reading (French)',                                     'مجال اللغة الفرنسية / الأجنبية (3P–6P)', true),
        (v_school_id, 'FR_PROD',  'Production écrite, écriture et dictée',               'الإنتاج الكتابي والخط والإملاء (الفرنسية)',   'Written Production, Handwriting & Dictation (French)', 'مجال اللغة الفرنسية / الأجنبية (3P–6P)', true),
        (v_school_id, 'ANG',      'Anglais',                                             'اللغة الإنجليزية',                             'English',                                              'مجال اللغة الأجنبية (5P–6P)', true);

    -- 6. Seed Curriculum for each Niveau (1P..6P), all with coefficient = 1
    INSERT INTO public.curriculum (
        school_id, niveau_id, section_id, subject_id, coefficient, exam_types, is_mandatory, is_active, weekly_hours
    )
    VALUES
        -- 1P (1ère année primaire)
        (v_school_id, v_n1p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_ECRIT', 'AR_LECT', 'AR_PROD'],                     true, true, 0),
        (v_school_id, v_n1p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'EVEIL', 'TECH'],                                         true, true, 0),
        (v_school_id, v_n1p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'ART', 'MUS', 'EPS'],                                    true, true, 0),

        -- 2P (2ème année primaire)
        (v_school_id, v_n2p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_LECT', 'AR_ECRIT', 'AR_PROD'],                     true, true, 0),
        (v_school_id, v_n2p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'TECH', 'EVEIL'],                                         true, true, 0),
        (v_school_id, v_n2p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'MUS', 'ART', 'EPS'],                                    true, true, 0),

        -- 3P (3ème année primaire)
        (v_school_id, v_n3p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_LECT', 'AR_GRAM', 'AR_PROD'],                      true, true, 0),
        (v_school_id, v_n3p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'EVEIL', 'TECH'],                                         true, true, 0),
        (v_school_id, v_n3p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'ART', 'MUS', 'EPS'],                                    true, true, 0),
        (v_school_id, v_n3p, NULL, v_dom_fr,  1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD'],                                 true, true, 0),

        -- 4P (4ème année primaire)
        (v_school_id, v_n4p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_LECT', 'AR_GRAM', 'AR_PROD'],                      true, true, 0),
        (v_school_id, v_n4p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'EVEIL', 'TECH'],                                         true, true, 0),
        (v_school_id, v_n4p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'ART', 'MUS', 'EPS'],                                    true, true, 0),
        (v_school_id, v_n4p, NULL, v_dom_fr,  1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD'],                                 true, true, 0),

        -- 5P (5ème année primaire)
        (v_school_id, v_n5p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_LECT', 'AR_GRAM', 'AR_PROD'],                      true, true, 0),
        (v_school_id, v_n5p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'EVEIL', 'TECH'],                                         true, true, 0),
        (v_school_id, v_n5p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'HIST', 'GEO', 'CIV', 'ART', 'MUS', 'EPS'],              true, true, 0),
        (v_school_id, v_n5p, NULL, v_dom_le,  1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD', 'ANG'],                          true, true, 0),

        -- 6P (6ème année primaire)
        (v_school_id, v_n6p, NULL, v_dom_ar,  1.0, ARRAY['AR_ORAL', 'AR_LECT', 'AR_GRAM', 'AR_PROD'],                      true, true, 0),
        (v_school_id, v_n6p, NULL, v_dom_sci, 1.0, ARRAY['MATH', 'EVEIL', 'TECH'],                                         true, true, 0),
        (v_school_id, v_n6p, NULL, v_dom_soc, 1.0, ARRAY['ISLAM', 'HIST', 'GEO', 'CIV', 'ART', 'MUS', 'EPS'],              true, true, 0),
        (v_school_id, v_n6p, NULL, v_dom_le,  1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD', 'ANG'],                          true, true, 0);

    RAISE NOTICE 'Successfully seeded primary curriculum for Fajr AlBayan (school_id=%)', v_school_id;
END $$;

COMMIT;
