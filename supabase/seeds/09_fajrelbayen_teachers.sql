-- ==============================================================================
-- Seed 09: Insert / update 14 primary teachers & assignments for Fajr AlBayan
-- Owner: fajrelbayen@gmail.com (school_id = 5e2f3234-7f50-4048-b911-ff20222d2676)
-- ==============================================================================
-- 1. Extends DOM_FR (1P-2P) and DOM_LE (1P-4P) in public.curriculum and updates
--    FR_* / ANG exam_types descriptions to cover 1P-6P.
-- 2. Updates existing teacher bochra@gmail.com ("Bochra Ouhebi") and inserts the
--    remaining 13 teachers (auth.users, auth.identities, public.users).
-- 3. Assigns each teacher's active teacher_assignments rows across the 5 Primary
--    Domains (DOM_AR, DOM_SCI, DOM_SOC, DOM_FR, DOM_LE), niveaux (1P..6P), and
--    classes (1ere-Sanefer..6eme-Tafawek).
-- ==============================================================================

BEGIN;

DO $$
DECLARE
  v_school_id    UUID;
  v_n1p          UUID;
  v_n2p          UUID;
  v_n3p          UUID;
  v_n4p          UUID;
  v_n5p          UUID;
  v_n6p          UUID;
  v_dom_ar       UUID;
  v_dom_sci      UUID;
  v_dom_soc      UUID;
  v_dom_fr       UUID;
  v_dom_le       UUID;
  v_rec          RECORD;
  v_assign       RECORD;
  v_user_id      UUID;
  v_password     TEXT;
  v_enc_password TEXT;
  v_nationality  TEXT;
  v_sub_id       UUID;
  v_niv_id       UUID;
  v_cls_id       UUID;
BEGIN
  -- 1. Resolve school_id from owner fajrelbayen@gmail.com
  SELECT school_id INTO v_school_id
  FROM public.users
  WHERE lower(email) = 'fajrelbayen@gmail.com'
    AND school_id IS NOT NULL
  LIMIT 1;

  IF v_school_id IS NULL THEN
    RAISE EXCEPTION 'Target school for fajrelbayen@gmail.com not found';
  END IF;

  -- 2. Resolve 1P..6P niveaux
  SELECT id INTO v_n1p FROM public.niveaux WHERE code = '1P';
  SELECT id INTO v_n2p FROM public.niveaux WHERE code = '2P';
  SELECT id INTO v_n3p FROM public.niveaux WHERE code = '3P';
  SELECT id INTO v_n4p FROM public.niveaux WHERE code = '4P';
  SELECT id INTO v_n5p FROM public.niveaux WHERE code = '5P';
  SELECT id INTO v_n6p FROM public.niveaux WHERE code = '6P';

  -- 3. Resolve the 5 official Primary Domain subjects
  SELECT id INTO v_dom_ar  FROM public.subjects WHERE school_id = v_school_id AND code = 'DOM_AR'  LIMIT 1;
  SELECT id INTO v_dom_sci FROM public.subjects WHERE school_id = v_school_id AND code = 'DOM_SCI' LIMIT 1;
  SELECT id INTO v_dom_soc FROM public.subjects WHERE school_id = v_school_id AND code = 'DOM_SOC' LIMIT 1;
  SELECT id INTO v_dom_fr  FROM public.subjects WHERE school_id = v_school_id AND code = 'DOM_FR'  LIMIT 1;
  SELECT id INTO v_dom_le  FROM public.subjects WHERE school_id = v_school_id AND code = 'DOM_LE'  LIMIT 1;

  IF v_dom_ar IS NULL OR v_dom_sci IS NULL OR v_dom_soc IS NULL
     OR v_dom_fr IS NULL OR v_dom_le IS NULL THEN
    RAISE EXCEPTION 'All 5 Primary Domain subjects (DOM_AR, DOM_SCI, DOM_SOC, DOM_FR, DOM_LE) must exist';
  END IF;

  -- 4. Extend DOM_FR (1P-2P) & DOM_LE (1P-4P) in curriculum and align exam_types descriptions
  UPDATE public.exam_types
  SET description = 'مجال اللغة الفرنسية / الأجنبية (1P–6P)'
  WHERE school_id = v_school_id
    AND code IN ('FR_ORAL', 'FR_LECT', 'FR_PROD');

  UPDATE public.exam_types
  SET description = 'مجال اللغة الأجنبية (1P–6P)'
  WHERE school_id = v_school_id
    AND code = 'ANG';

  INSERT INTO public.curriculum (
    school_id, niveau_id, section_id, subject_id, coefficient, exam_types, is_mandatory, is_active, weekly_hours
  )
  VALUES
    (v_school_id, v_n1p, NULL, v_dom_fr, 1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD'], true, true, 0),
    (v_school_id, v_n2p, NULL, v_dom_fr, 1.0, ARRAY['FR_ORAL', 'FR_LECT', 'FR_PROD'], true, true, 0),
    (v_school_id, v_n1p, NULL, v_dom_le, 1.0, ARRAY['ANG'], true, true, 0),
    (v_school_id, v_n2p, NULL, v_dom_le, 1.0, ARRAY['ANG'], true, true, 0),
    (v_school_id, v_n3p, NULL, v_dom_le, 1.0, ARRAY['ANG'], true, true, 0),
    (v_school_id, v_n4p, NULL, v_dom_le, 1.0, ARRAY['ANG'], true, true, 0)
  ON CONFLICT (school_id, niveau_id, section_key, subject_id) DO UPDATE
    SET exam_types = EXCLUDED.exam_types,
        is_active  = true;

  -- 5. Teacher roster
  CREATE TEMP TABLE tmp_fajr_teachers (
    seq       INT,
    full_name TEXT,
    email     TEXT,
    gender    CHAR(1)
  ) ON COMMIT DROP;

  INSERT INTO tmp_fajr_teachers (seq, full_name, email, gender) VALUES
    (1,  'Bochra Ouhebi',   'bochra@gmail.com',               'F'),
    (2,  'Eya Nakhli',      'eya.nakhli@fajralbayan.app',     'F'),
    (3,  'Samir Chebi',     'samir.chebi@fajralbayan.app',    'M'),
    (4,  'Hajer Saadli',    'hajer.saadli@fajralbayan.app',   'F'),
    (5,  'Islem Bouzidi',   'islem.bouzidi@fajralbayan.app',  'F'),
    (6,  'Rawdha Ben Azouz','rawdha.benazouz@fajralbayan.app','F'),
    (7,  'Faouzia Sayeh',   'faouzia.sayeh@fajralbayan.app',  'F'),
    (8,  'Houde Kemla',     'houde.kemla@fajralbayan.app',    'F'),
    (9,  'Hind Jaiid',      'hind.jaiid@fajralbayan.app',     'F'),
    (10, 'Naima Ouni',      'naima.ouni@fajralbayan.app',     'F'),
    (11, 'Kawther Chhaibi', 'kawther.chhaibi@fajralbayan.app','F'),
    (12, 'Zahra Chouk',     'zahra.chouk@fajralbayan.app',    'F'),
    (13, 'Mohamed',         'mohamed.sport@fajralbayan.app',  'M'),
    (14, 'Khawla Maamria',  'khawla.maamria@fajralbayan.app', 'F');

  -- 6. Teacher assignments across Primary Domains, Niveaux, and Classes
  CREATE TEMP TABLE tmp_fajr_teacher_assignments (
    email        TEXT,
    subject_code TEXT,
    niveau_code  TEXT,
    class_name   TEXT
  ) ON COMMIT DROP;

  INSERT INTO tmp_fajr_teacher_assignments (email, subject_code, niveau_code, class_name) VALUES
    -- Bochra Ouhebi: arabe + science + technologies (1ere-Sanefer)
    ('bochra@gmail.com',                'DOM_AR',  '1P', '1ere-Sanefer'),
    ('bochra@gmail.com',                'DOM_SCI', '1P', '1ere-Sanefer'),

    -- Eya Nakhli: arabe + science + technologies (2eme-Tahadi)
    ('eya.nakhli@fajralbayan.app',      'DOM_AR',  '2P', '2eme-Tahadi'),
    ('eya.nakhli@fajralbayan.app',      'DOM_SCI', '2P', '2eme-Tahadi'),

    -- Samir Chebi: arabe + islamia (3eme-Janna); tarikh+joghrafya+madnia (5eme-Chebbi, 5eme-Farabi, 6eme-Tafawek)
    ('samir.chebi@fajralbayan.app',     'DOM_AR',  '3P', '3eme-Janna'),
    ('samir.chebi@fajralbayan.app',     'DOM_SOC', '3P', '3eme-Janna'),
    ('samir.chebi@fajralbayan.app',     'DOM_SOC', '5P', '5eme-Chebbi'),
    ('samir.chebi@fajralbayan.app',     'DOM_SOC', '5P', '5eme-Farabi'),
    ('samir.chebi@fajralbayan.app',     'DOM_SOC', '6P', '6eme-Tafawek'),

    -- Hajer Saadli: science + technologies (3eme-Janna, 5eme-Chebbi, 5eme-Farabi)
    ('hajer.saadli@fajralbayan.app',    'DOM_SCI', '3P', '3eme-Janna'),
    ('hajer.saadli@fajralbayan.app',    'DOM_SCI', '5P', '5eme-Chebbi'),
    ('hajer.saadli@fajralbayan.app',    'DOM_SCI', '5P', '5eme-Farabi'),

    -- Islem Bouzidi: francais (1ere-Sanefer, 2eme-Tahadi, 3eme-Janna)
    ('islem.bouzidi@fajralbayan.app',   'DOM_FR',  '1P', '1ere-Sanefer'),
    ('islem.bouzidi@fajralbayan.app',   'DOM_FR',  '2P', '2eme-Tahadi'),
    ('islem.bouzidi@fajralbayan.app',   'DOM_FR',  '3P', '3eme-Janna'),

    -- Rawdha Ben Azouz: francais (4eme-Lynne)
    ('rawdha.benazouz@fajralbayan.app', 'DOM_FR',  '4P', '4eme-Lynne'),

    -- Faouzia Sayeh: arabe + islamia (4eme-Lynne)
    ('faouzia.sayeh@fajralbayan.app',   'DOM_AR',  '4P', '4eme-Lynne'),
    ('faouzia.sayeh@fajralbayan.app',   'DOM_SOC', '4P', '4eme-Lynne'),

    -- Houde Kemla: science + technologies (4eme-Lynne, 6eme-Tafawek)
    ('houde.kemla@fajralbayan.app',     'DOM_SCI', '4P', '4eme-Lynne'),
    ('houde.kemla@fajralbayan.app',     'DOM_SCI', '6P', '6eme-Tafawek'),

    -- Hind Jaiid: francais (5eme-Chebbi, 5eme-Farabi, 6eme-Tafawek -> DOM_LE)
    ('hind.jaiid@fajralbayan.app',      'DOM_LE',  '5P', '5eme-Chebbi'),
    ('hind.jaiid@fajralbayan.app',      'DOM_LE',  '5P', '5eme-Farabi'),
    ('hind.jaiid@fajralbayan.app',      'DOM_LE',  '6P', '6eme-Tafawek'),

    -- Naima Ouni: arabe + islamia (5eme-Chebbi, 5eme-Farabi, 6eme-Tafawek)
    ('naima.ouni@fajralbayan.app',      'DOM_AR',  '5P', '5eme-Chebbi'),
    ('naima.ouni@fajralbayan.app',      'DOM_AR',  '5P', '5eme-Farabi'),
    ('naima.ouni@fajralbayan.app',      'DOM_AR',  '6P', '6eme-Tafawek'),
    ('naima.ouni@fajralbayan.app',      'DOM_SOC', '5P', '5eme-Chebbi'),
    ('naima.ouni@fajralbayan.app',      'DOM_SOC', '5P', '5eme-Farabi'),
    ('naima.ouni@fajralbayan.app',      'DOM_SOC', '6P', '6eme-Tafawek'),

    -- Kawther Chhaibi: anglais (5eme-Chebbi, 5eme-Farabi, 6eme-Tafawek)
    ('kawther.chhaibi@fajralbayan.app', 'DOM_LE',  '5P', '5eme-Chebbi'),
    ('kawther.chhaibi@fajralbayan.app', 'DOM_LE',  '5P', '5eme-Farabi'),
    ('kawther.chhaibi@fajralbayan.app', 'DOM_LE',  '6P', '6eme-Tafawek'),

    -- Zahra Chouk: anglais (1ere-Sanefer, 2eme-Tahadi, 3eme-Janna, 4eme-Lynne)
    ('zahra.chouk@fajralbayan.app',     'DOM_LE',  '1P', '1ere-Sanefer'),
    ('zahra.chouk@fajralbayan.app',     'DOM_LE',  '2P', '2eme-Tahadi'),
    ('zahra.chouk@fajralbayan.app',     'DOM_LE',  '3P', '3eme-Janna'),
    ('zahra.chouk@fajralbayan.app',     'DOM_LE',  '4P', '4eme-Lynne'),

    -- Mohamed: sport / EPS (all 7 classes 1P..6P)
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '1P', '1ere-Sanefer'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '2P', '2eme-Tahadi'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '3P', '3eme-Janna'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '4P', '4eme-Lynne'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '5P', '5eme-Chebbi'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '5P', '5eme-Farabi'),
    ('mohamed.sport@fajralbayan.app',   'DOM_SOC', '6P', '6eme-Tafawek'),

    -- Khawla Maamria: musique / MUS (all 7 classes 1P..6P)
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '1P', '1ere-Sanefer'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '2P', '2eme-Tahadi'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '3P', '3eme-Janna'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '4P', '4eme-Lynne'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '5P', '5eme-Chebbi'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '5P', '5eme-Farabi'),
    ('khawla.maamria@fajralbayan.app',  'DOM_SOC', '6P', '6eme-Tafawek');

  -- 7. Upsert teachers in auth.users, auth.identities, and public.users
  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  FOR v_rec IN SELECT * FROM tmp_fajr_teachers ORDER BY seq LOOP
    v_nationality := CASE WHEN v_rec.gender = 'M' THEN 'Tunisien' ELSE 'Tunisienne' END;
    v_password    := 'FajrProf@' || lpad((((v_rec.seq * 7919 + 1301) % 9000) + 1000)::text, 4, '0');

    SELECT id INTO v_user_id
    FROM public.users
    WHERE school_id = v_school_id
      AND lower(email) = lower(v_rec.email)
    LIMIT 1;

    IF v_user_id IS NULL THEN
      v_user_id := gen_random_uuid();
      v_enc_password := extensions.crypt(v_password, extensions.gen_salt('bf', 6));

      INSERT INTO auth.users (
        instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
        confirmation_token, recovery_token, email_change_token_new, email_change,
        phone_change, phone_change_token, reauthentication_token,
        raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous,
        created_at, updated_at
      ) VALUES (
        '00000000-0000-0000-0000-000000000000',
        v_user_id, 'authenticated', 'authenticated', v_rec.email, v_enc_password, NOW(),
        '', '', '', '', '', '', '',
        '{"provider":"email","providers":["email"]}'::jsonb,
        jsonb_build_object('role', 'teacher', 'full_name', v_rec.full_name, 'school_id', v_school_id),
        false, false, NOW(), NOW()
      );

      INSERT INTO auth.identities (
        id, user_id, provider_id, provider, identity_data, last_sign_in_at, created_at, updated_at
      ) VALUES (
        gen_random_uuid(), v_user_id, v_user_id::text, 'email',
        jsonb_build_object('sub', v_user_id::text, 'email', v_rec.email, 'email_verified', true, 'phone_verified', false),
        NOW(), NOW(), NOW()
      );

      INSERT INTO public.users (
        id, school_id, role, full_name, email, is_active, initial_password,
        gender, nationality, account_status, force_password_change, visible_in_student_app
      ) VALUES (
        v_user_id, v_school_id, 'teacher'::public.user_role, v_rec.full_name, v_rec.email,
        true, v_password, v_rec.gender, v_nationality, 'active', false, true
      );
    ELSE
      UPDATE public.users
      SET full_name              = v_rec.full_name,
          gender                 = v_rec.gender,
          nationality            = v_nationality,
          is_active              = true,
          account_status         = 'active',
          visible_in_student_app = true
      WHERE id = v_user_id;
    END IF;

    -- Deactivate prior assignments for this teacher so repeated runs stay exact
    UPDATE public.teacher_assignments
    SET is_active = false
    WHERE school_id = v_school_id
      AND teacher_id = v_user_id
      AND is_active = true;

    -- Insert current active assignments
    FOR v_assign IN
      SELECT * FROM tmp_fajr_teacher_assignments WHERE lower(email) = lower(v_rec.email)
    LOOP
      SELECT id INTO v_sub_id
      FROM public.subjects
      WHERE school_id = v_school_id AND code = v_assign.subject_code
      LIMIT 1;

      SELECT id INTO v_niv_id
      FROM public.niveaux
      WHERE code = v_assign.niveau_code
      LIMIT 1;

      SELECT id INTO v_cls_id
      FROM public.classes
      WHERE school_id = v_school_id
        AND niveau_id = v_niv_id
        AND name = v_assign.class_name
      LIMIT 1;

      IF v_sub_id IS NULL OR v_niv_id IS NULL OR v_cls_id IS NULL THEN
        RAISE EXCEPTION 'Missing lookup for %: sub=%, niv=%, cls=%',
          v_rec.email, v_assign.subject_code, v_assign.niveau_code, v_assign.class_name;
      END IF;

      INSERT INTO public.teacher_assignments (
        school_id, teacher_id, subject_id, niveau_id, class_id, is_active
      ) VALUES (
        v_school_id, v_user_id, v_sub_id, v_niv_id, v_cls_id, true
      );
    END LOOP;
  END LOOP;

  RAISE NOTICE 'Successfully seeded 14 teachers and 50 assignments for school %', v_school_id;
END $$;

COMMIT;
