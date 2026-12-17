-- Seed 08: Insert 124 primary students for Fajr AlBayan (fajrelbayen@gmail.com)
-- School ID: 5e2f3234-7f50-4048-b911-ff20222d2676
-- Class assignments:
--   1P  -> 1ere-Sanefer  (fed3cd4a-cc1b-4658-81cd-375494d200b4)
--   2P  -> 2eme-Tahadi   (f756b3df-7e65-4a35-a5db-3e94d2c08b6b)
--   3P  -> 3eme-Janna    (79255f8c-a2ff-482d-a4df-2143fbc47b63)
--   4P  -> 4eme-Lynne    (7eec8949-4b3b-4485-bf68-38b12c64175a)
--   5P أ -> 5eme-Farabi  (0abd4dda-2f2b-488d-869d-155bb730ff90)
--   5P ب -> 5eme-Chebbi  (17be2dd6-61f2-4131-8be3-e32d2d070b86)
--   6P  -> 6eme-Tafawek  (4309152d-26be-4dec-9cef-2ef3a924ecd9)

BEGIN;

DO $$
DECLARE
  v_school_id      CONSTANT UUID := '5e2f3234-7f50-4048-b911-ff20222d2676';
  v_year_id        UUID;
  v_existing_id    UUID;
  v_user_id        UUID;
  v_niveau_id      UUID;
  v_niveau_name    TEXT;
  v_class_id       UUID;
  v_email          TEXT;
  v_student_code   TEXT;
  v_password       TEXT;
  v_enc_password   TEXT;
  v_nationality    TEXT;
  v_rec            RECORD;
BEGIN
  -- Verify school exists
  IF NOT EXISTS (SELECT 1 FROM public.schools WHERE id = v_school_id) THEN
    RAISE EXCEPTION 'Target school % not found', v_school_id;
  END IF;

  -- Resolve current academic year
  SELECT id
  INTO v_year_id
  FROM public.academic_years
  WHERE school_id = v_school_id AND is_current = true
  ORDER BY created_at DESC
  LIMIT 1;

  IF v_year_id IS NULL THEN
    RAISE EXCEPTION 'No active academic year found for school %', v_school_id;
  END IF;

  CREATE TEMP TABLE tmp_fajr_students (
    seq          INT,
    niveau_code  TEXT,
    class_name   TEXT,
    full_name    TEXT,
    dob          DATE,
    phone        TEXT,
    gender       CHAR(1)
  ) ON COMMIT DROP;

  INSERT INTO tmp_fajr_students (seq, niveau_code, class_name, full_name, dob, phone, gender) VALUES
    -- ── السنة 1 (1P -> 1ere-Sanefer) — 16 élèves ──
    (1,   '1P', '1ere-Sanefer', 'أحمد جعيّط',             '2020-02-28', NULL,       'M'),
    (2,   '1P', '1ere-Sanefer', 'إلياس القرقني',          '2020-12-12', '25275028', 'M'),
    (3,   '1P', '1ere-Sanefer', 'باديس المجبري',          '2020-01-02', '22943126', 'M'),
    (4,   '1P', '1ere-Sanefer', 'باديس العياري',          '2020-04-23', '55681844', 'M'),
    (5,   '1P', '1ere-Sanefer', 'بيان المهدوي',           '2020-12-23', '23163820', 'F'),
    (6,   '1P', '1ere-Sanefer', 'رسلان المكني',           '2020-01-17', '97294073', 'M'),
    (7,   '1P', '1ere-Sanefer', 'زكرياء الثابتي',         '2020-10-03', '50938664', 'M'),
    (8,   '1P', '1ere-Sanefer', 'عهد الذوادي',            '2020-11-10', '29280793', 'F'),
    (9,   '1P', '1ere-Sanefer', 'كوثر بن سليمان',         '2020-09-18', NULL,       'F'),
    (10,  '1P', '1ere-Sanefer', 'ليندا الحطاب',           '2020-06-03', '53883334', 'F'),
    (11,  '1P', '1ere-Sanefer', 'ميساء خماخم',            '2020-08-01', '28188297', 'F'),
    (12,  '1P', '1ere-Sanefer', 'محمد الحبيب بن حسين',    '2020-01-01', '22819935', 'M'),
    (13,  '1P', '1ere-Sanefer', 'يمان عجيلي',             '2020-06-26', '22556787', 'M'),
    (14,  '1P', '1ere-Sanefer', 'يمنى الصماري',           '2020-09-26', '29628426', 'F'),
    (15,  '1P', '1ere-Sanefer', 'وجدان الطيبي',           '2020-05-02', '56920677', 'F'),
    (16,  '1P', '1ere-Sanefer', 'مالك عمارة',             '2020-08-23', NULL,       'M'),

    -- ── السنة 2 (2P -> 2eme-Tahadi) — 18 élèves ──
    (17,  '2P', '2eme-Tahadi',  'أحمد الجوادي',           '2019-04-13', '22025624', 'M'),
    (18,  '2P', '2eme-Tahadi',  'آلاء الشريف',            '2019-10-06', '97373729', 'F'),
    (19,  '2P', '2eme-Tahadi',  'آمنة مالوش',             '2019-07-01', '29508270', 'F'),
    (20,  '2P', '2eme-Tahadi',  'آدم بوقرة',              '2019-08-15', '54431608', 'M'),
    (21,  '2P', '2eme-Tahadi',  'اِيلين العرابي',         '2019-09-25', '21817232', 'F'),
    (22,  '2P', '2eme-Tahadi',  'بية العياري',            '2019-12-30', '46864264', 'F'),
    (23,  '2P', '2eme-Tahadi',  'جاد الله الكافي',        '2019-04-20', '58458887', 'M'),
    (24,  '2P', '2eme-Tahadi',  'صوفية سويدان',           '2019-05-09', '29630261', 'F'),
    (25,  '2P', '2eme-Tahadi',  'سعد الضيف',              '2019-08-10', '97468090', 'M'),
    (26,  '2P', '2eme-Tahadi',  'عمر السالمي',            '2018-07-03', '97107040', 'M'),
    (27,  '2P', '2eme-Tahadi',  'عبد الرحمان الفارسي',    '2018-07-09', '20781872', 'M'),
    (28,  '2P', '2eme-Tahadi',  'عائشة الخراط',           '2019-10-11', '50138790', 'F'),
    (29,  '2P', '2eme-Tahadi',  'عبد الرحمان السامي',     '2019-06-12', '58969072', 'M'),
    (30,  '2P', '2eme-Tahadi',  'محمد القداح',            '2019-11-27', '99416950', 'M'),
    (31,  '2P', '2eme-Tahadi',  'ملاك باكر',              '2019-11-25', '27169382', 'F'),
    (32,  '2P', '2eme-Tahadi',  'يوسف الثابتي',           '2019-06-25', '50938664', 'M'),
    (33,  '2P', '2eme-Tahadi',  'يعقوب الصماري',          '2019-01-08', '29628426', 'M'),
    (34,  '2P', '2eme-Tahadi',  'يحي صماره',              '2019-01-31', '28101571', 'M'),

    -- ── السنة 3 (3P -> 3eme-Janna) — 19 élèves ──
    (35,  '3P', '3eme-Janna',   'أيهم المهدوي',           '2018-06-01', '23163820', 'M'),
    (36,  '3P', '3eme-Janna',   'إيمان قدونة',            '2018-09-06', '98696001', 'F'),
    (37,  '3P', '3eme-Janna',   'سليم عطي',               '2018-01-08', '28369150', 'M'),
    (38,  '3P', '3eme-Janna',   'عبد الرحمان جعيّط',      '2018-11-03', '93617317', 'M'),
    (39,  '3P', '3eme-Janna',   'عهد الجوادي',            '2018-07-02', '97373161', 'F'),
    (40,  '3P', '3eme-Janna',   'عائشة العياري',          '2017-12-03', '26017868', 'F'),
    (41,  '3P', '3eme-Janna',   'فرات الشامخي',           '2018-09-03', '25599518', 'M'),
    (42,  '3P', '3eme-Janna',   'فيروز عمر',              '2018-05-07', '50912888', 'F'),
    (43,  '3P', '3eme-Janna',   'محمد قصي باكر',          '2018-03-10', '50517378', 'M'),
    (44,  '3P', '3eme-Janna',   'مريم الثّابوتي',         '2018-02-12', '24554713', 'F'),
    (45,  '3P', '3eme-Janna',   'محمد الذوادي',           '2018-11-09', '29280793', 'M'),
    (46,  '3P', '3eme-Janna',   'ميار ميلاد',             '2018-08-28', '29876677', 'F'),
    (47,  '3P', '3eme-Janna',   'مالك العبيدي',           '2018-04-19', '21656017', 'M'),
    (48,  '3P', '3eme-Janna',   'ميار خماخم',             '2018-08-05', '28188297', 'F'),
    (49,  '3P', '3eme-Janna',   'منيار باكر',             '2018-03-10', '50517378', 'F'),
    (50,  '3P', '3eme-Janna',   'محمد بيرم البراق',       '2018-11-08', '56872958', 'M'),
    (51,  '3P', '3eme-Janna',   'يعقوب الجوادي',          '2018-07-02', '97373161', 'M'),
    (52,  '3P', '3eme-Janna',   'فارس الفريقي',           '2018-11-25', '23347500', 'M'),
    (53,  '3P', '3eme-Janna',   'سلمان الزرمديني',        '2018-09-09', '50831239', 'M'),

    -- ── السنة 4 (4P -> 4eme-Lynne) — 21 élèves ──
    (54,  '4P', '4eme-Lynne',   'إبراهيم الوسلاتي',       '2017-10-22', '52123979', 'M'),
    (55,  '4P', '4eme-Lynne',   'إلين رقوبي',             '2017-02-17', '51806027', 'F'),
    (56,  '4P', '4eme-Lynne',   'إياد الخريبي',           '2017-08-09', '29648507', 'M'),
    (57,  '4P', '4eme-Lynne',   'إسراء الضيف',            '2013-12-18', '20641609', 'F'),
    (58,  '4P', '4eme-Lynne',   'بيرم المجبري',           '2017-08-18', '22943126', 'M'),
    (59,  '4P', '4eme-Lynne',   'جاد الحامدي',            '2017-06-27', '28263866', 'M'),
    (60,  '4P', '4eme-Lynne',   'زيد الذوادي',            '2017-06-21', '29280793', 'M'),
    (61,  '4P', '4eme-Lynne',   'عائشة جعيّط',            '2017-05-31', '93617317', 'F'),
    (62,  '4P', '4eme-Lynne',   'فروزان طرابلسي',         '2016-08-19', '23194732', 'F'),
    (63,  '4P', '4eme-Lynne',   'لؤي القلال',             '2017-05-21', '25433173', 'M'),
    (64,  '4P', '4eme-Lynne',   'ميسان كمون',             '2017-07-07', '93759003', 'F'),
    (65,  '4P', '4eme-Lynne',   'محمد جود ساسي',          '2017-12-19', '20569480', 'M'),
    (66,  '4P', '4eme-Lynne',   'مريم جراي',              '2017-08-08', '23735147', 'F'),
    (67,  '4P', '4eme-Lynne',   'محمد جبريل الكافي',      '2016-12-02', '58458887', 'M'),
    (68,  '4P', '4eme-Lynne',   'محمد ياسين المباركي',    '2017-04-13', '24554713', 'M'),
    (69,  '4P', '4eme-Lynne',   'نيسان المجبري',          '2017-12-29', '95898926', 'F'),
    (70,  '4P', '4eme-Lynne',   'نوران العياري',          '2017-12-13', '55681844', 'F'),
    (71,  '4P', '4eme-Lynne',   'هداية خشين',             '2017-07-11', '24431214', 'F'),
    (72,  '4P', '4eme-Lynne',   'يقين زقية',              '2017-04-12', '28245790', 'F'),
    (73,  '4P', '4eme-Lynne',   'آدم الفريقي',            '2017-04-05', '23347500', 'M'),
    (74,  '4P', '4eme-Lynne',   'سارة عمارة',             '2017-10-13', NULL,       'F'),

    -- ── السنة 5 أ (5P -> 5eme-Farabi) — 17 élèves ──
    (75,  '5P', '5eme-Farabi',  'أرسلان ميلاد',           '2016-07-27', NULL,       'M'),
    (76,  '5P', '5eme-Farabi',  'أحمد صماره',             '2016-10-25', NULL,       'M'),
    (77,  '5P', '5eme-Farabi',  'أحمد باديس غزواني',      '2016-11-26', NULL,       'M'),
    (78,  '5P', '5eme-Farabi',  'أحمد السامي',            '2016-05-10', NULL,       'M'),
    (79,  '5P', '5eme-Farabi',  'آلاء الشريقي',           '2016-10-23', NULL,       'F'),
    (80,  '5P', '5eme-Farabi',  'آدم الزرقي',             '2016-10-20', NULL,       'M'),
    (81,  '5P', '5eme-Farabi',  'إيلاف سعد الله',         '2016-02-14', NULL,       'F'),
    (82,  '5P', '5eme-Farabi',  'سليمة جعيّط',            '2016-05-26', NULL,       'F'),
    (83,  '5P', '5eme-Farabi',  'لجين القضامي',           '2016-09-17', NULL,       'F'),
    (84,  '5P', '5eme-Farabi',  'مايا الدخلاوي',          '2016-08-28', NULL,       'F'),
    (85,  '5P', '5eme-Farabi',  'محمد الخراط',            '2016-08-02', NULL,       'M'),
    (86,  '5P', '5eme-Farabi',  'محمد ياسين الثابوتي',    '2016-12-07', NULL,       'M'),
    (87,  '5P', '5eme-Farabi',  'محمد أمين الشهيبي',      '2016-03-09', NULL,       'M'),
    (88,  '5P', '5eme-Farabi',  'محمد بيرم المحفوظي',     '2016-04-26', NULL,       'M'),
    (89,  '5P', '5eme-Farabi',  'يمنى عجيلي',             '2016-08-17', NULL,       'F'),
    (90,  '5P', '5eme-Farabi',  'عمر قويعة',              '2016-01-29', NULL,       'M'),
    (91,  '5P', '5eme-Farabi',  'هارون العياري',          '2016-08-30', NULL,       'M'),

    -- ── السنة 5 ب (5P -> 5eme-Chebbi) — 11 élèves ──
    (92,  '5P', '5eme-Chebbi',  'أحمد الرّعيني',          '2015-06-29', NULL,       'M'),
    (93,  '5P', '5eme-Chebbi',  'أحمد الحامدي',           '2016-04-26', NULL,       'M'),
    (94,  '5P', '5eme-Chebbi',  'حامد الدبوسي',           '2014-11-02', NULL,       'M'),
    (95,  '5P', '5eme-Chebbi',  'إبراهيم الحماص',         '2016-11-26', NULL,       'M'),
    (96,  '5P', '5eme-Chebbi',  'تقوى الدبوسي',           '2016-09-10', NULL,       'F'),
    (97,  '5P', '5eme-Chebbi',  'فضيلة باكر',             '2015-09-17', NULL,       'F'),
    (98,  '5P', '5eme-Chebbi',  'محمد عزيز باكر',         '2015-06-30', NULL,       'M'),
    (99,  '5P', '5eme-Chebbi',  'عمر الذوادي',            '2016-01-25', NULL,       'M'),
    (100, '5P', '5eme-Chebbi',  'عمر بن علية',            '2016-06-02', NULL,       'M'),
    (101, '5P', '5eme-Chebbi',  'يوسف البرقاوي',          '2014-11-30', NULL,       'M'),
    (102, '5P', '5eme-Chebbi',  'يحي مالوش',              '2016-09-27', NULL,       'M'),

    -- ── السنة 6 (6P -> 6eme-Tafawek) — 22 élèves ──
    (103, '6P', '6eme-Tafawek', 'آدم  بن غانم',           '2015-11-24', '52423580', 'M'),
    (104, '6P', '6eme-Tafawek', 'آدم الشريقي',            '2015-10-28', '29430022', 'M'),
    (105, '6P', '6eme-Tafawek', 'آدم العلويني',           '2015-10-19', '51029020', 'M'),
    (106, '6P', '6eme-Tafawek', 'استبرق بكوشي',           '2015-06-08', '29804135', 'F'),
    (107, '6P', '6eme-Tafawek', 'بية المثناني',           '2015-08-19', '29530939', 'F'),
    (108, '6P', '6eme-Tafawek', 'بسام الجريدي',           '2016-02-10', '28478485', 'M'),
    (109, '6P', '6eme-Tafawek', 'جوري ساسي',              '2015-12-29', '20569480', 'F'),
    (110, '6P', '6eme-Tafawek', 'زكرياء الوسلاتي',        '2015-03-28', '99948344', 'M'),
    (111, '6P', '6eme-Tafawek', 'زينب كشاط',              '2015-09-02', '22750282', 'F'),
    (112, '6P', '6eme-Tafawek', 'زينب زقية',              '2015-11-05', '28245790', 'F'),
    (113, '6P', '6eme-Tafawek', 'سارة الضيف',             '2016-01-17', '97468090', 'F'),
    (114, '6P', '6eme-Tafawek', 'فهد أبو خالد',           '2016-02-17', '53256687', 'M'),
    (115, '6P', '6eme-Tafawek', 'لجين بن حسين',           '2015-10-10', '22819935', 'F'),
    (116, '6P', '6eme-Tafawek', 'ميارة البراق',           '2015-05-11', '21700124', 'F'),
    (117, '6P', '6eme-Tafawek', 'محمد براء الغربي',       '2015-06-29', '23385077', 'M'),
    (118, '6P', '6eme-Tafawek', 'مرام عمر',               '2015-07-14', '50912888', 'F'),
    (119, '6P', '6eme-Tafawek', 'مرام خماخم',             '2015-06-28', '28188297', 'F'),
    (120, '6P', '6eme-Tafawek', 'مؤنس الطالبي',           '2015-10-17', NULL,       'M'),
    (121, '6P', '6eme-Tafawek', 'هارون الشامخي',          '2015-12-10', '25599518', 'M'),
    (122, '6P', '6eme-Tafawek', 'يوسف عطي',               '2015-04-11', '28369150', 'M'),
    (123, '6P', '6eme-Tafawek', 'ملاك بودن',              '2015-06-22', '29117822', 'F'),
    (124, '6P', '6eme-Tafawek', 'أسيل فزّاري',            '2015-02-21', '2149033',  'F');

  FOR v_rec IN
    SELECT * FROM tmp_fajr_students ORDER BY seq
  LOOP
    -- Resolve niveau
    SELECT id, name
    INTO v_niveau_id, v_niveau_name
    FROM public.niveaux
    WHERE code = v_rec.niveau_code
    LIMIT 1;

    IF v_niveau_id IS NULL THEN
      RAISE EXCEPTION 'Niveau % not found in public.niveaux', v_rec.niveau_code;
    END IF;

    -- Resolve class inside school
    SELECT id
    INTO v_class_id
    FROM public.classes
    WHERE school_id = v_school_id
      AND niveau_id = v_niveau_id
      AND name = v_rec.class_name
    LIMIT 1;

    IF v_class_id IS NULL THEN
      RAISE EXCEPTION 'Class % (%) not found for school %', v_rec.class_name, v_rec.niveau_code, v_school_id;
    END IF;

    v_email        := 'fb.' || lpad(v_rec.seq::text, 3, '0') || '@fajralbayan.app';
    v_student_code := 'STU-FB-' || lpad(v_rec.seq::text, 4, '0');
    -- Guaranteed bijection over 1000..9999 (gcd(7919, 9000) = 1), 9 chars readable password per student
    v_password     := 'Fajr@' || lpad((((v_rec.seq * 7919 + 1301) % 9000) + 1000)::text, 4, '0');
    v_nationality  := CASE WHEN v_rec.gender = 'M' THEN 'Tunisien' ELSE 'Tunisienne' END;

    -- Check idempotency by student_code OR email
    SELECT id
    INTO v_existing_id
    FROM public.users
    WHERE school_id = v_school_id
      AND (student_code = v_student_code OR LOWER(email) = LOWER(v_email))
    LIMIT 1;

    IF v_existing_id IS NULL THEN
      v_user_id      := gen_random_uuid();
      v_enc_password := extensions.crypt(v_password, extensions.gen_salt('bf', 6));

      -- Insert into auth.users (GoTrue email provider with confirmed email and non-null token strings)
      INSERT INTO auth.users (
        instance_id,
        id,
        aud,
        role,
        email,
        encrypted_password,
        email_confirmed_at,
        confirmation_token,
        recovery_token,
        email_change_token_new,
        email_change,
        phone_change,
        phone_change_token,
        reauthentication_token,
        raw_app_meta_data,
        raw_user_meta_data,
        is_sso_user,
        is_anonymous,
        created_at,
        updated_at
      ) VALUES (
        '00000000-0000-0000-0000-000000000000',
        v_user_id,
        'authenticated',
        'authenticated',
        v_email,
        v_enc_password,
        NOW(),
        '',
        '',
        '',
        '',
        '',
        '',
        '',
        '{"provider":"email","providers":["email"]}'::jsonb,
        jsonb_build_object(
          'role', 'student',
          'full_name', v_rec.full_name,
          'school_id', v_school_id
        ),
        false,
        false,
        NOW(),
        NOW()
      );

      -- Insert matching auth.identities row
      INSERT INTO auth.identities (
        id,
        user_id,
        provider_id,
        provider,
        identity_data,
        last_sign_in_at,
        created_at,
        updated_at
      ) VALUES (
        gen_random_uuid(),
        v_user_id,
        v_user_id::text,
        'email',
        jsonb_build_object(
          'sub', v_user_id::text,
          'email', v_email,
          'email_verified', true,
          'phone_verified', false
        ),
        NOW(),
        NOW(),
        NOW()
      );

      -- Insert profile row in public.users (trigger on_user_created inserts user_settings automatically)
      INSERT INTO public.users (
        id,
        school_id,
        role,
        full_name,
        email,
        phone,
        student_code,
        date_of_birth,
        is_active,
        initial_password,
        niveau,
        niveau_code,
        niveau_id,
        gender,
        nationality,
        account_status,
        force_password_change,
        visible_in_student_app
      ) VALUES (
        v_user_id,
        v_school_id,
        'student'::public.user_role,
        v_rec.full_name,
        v_email,
        v_rec.phone,
        v_student_code,
        v_rec.dob,
        true,
        v_password,
        v_niveau_name,
        v_rec.niveau_code,
        v_niveau_id,
        v_rec.gender,
        v_nationality,
        'active',
        false,
        true
      );
    ELSE
      v_user_id := v_existing_id;
      UPDATE public.users
      SET full_name    = v_rec.full_name,
          phone        = v_rec.phone,
          date_of_birth = v_rec.dob,
          niveau       = v_niveau_name,
          niveau_code  = v_rec.niveau_code,
          niveau_id    = v_niveau_id,
          gender       = v_rec.gender,
          nationality  = v_nationality,
          is_active    = true,
          account_status = 'active'
      WHERE id = v_user_id;
    END IF;

    -- Upsert active enrollment into class for current academic year
    INSERT INTO public.enrollments (
      school_id,
      user_id,
      class_id,
      academic_year_id,
      student_code,
      is_active
    ) VALUES (
      v_school_id,
      v_user_id,
      v_class_id,
      v_year_id,
      v_student_code,
      true
    )
    ON CONFLICT (user_id, academic_year_id) DO UPDATE
      SET class_id     = EXCLUDED.class_id,
          student_code = EXCLUDED.student_code,
          is_active    = true;
  END LOOP;
END $$;

COMMIT;
