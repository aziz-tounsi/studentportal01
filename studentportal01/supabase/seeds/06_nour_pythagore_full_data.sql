-- ==============================================================================
-- Seed Script: Full Rich Live Data for Nour El Houda Khalil (nour.new06@school.tn)
-- School: Lycée Pilote Pythagore
-- 
-- Generates:
--   1. 10 Global Notifications (announcements_global) with random attachments & images
--   2. 5 Class Messages (announcements_class) with random documents & schema
--   3. 5 Direct Student Messages (announcements_class targeted to Nour)
--   4. 10 Suggestions written by Nour with various statuses (replied, read, sent),
--      rich admin replies, and attached pictures/documents
--   5. Dynamic Absence Records (Maths, Physique, SVT, Info, Philo, Français) with
--      diverse hours, session types, medical/transport reasons, and justified flags
--   6. 10 Official Received Documents across all categories and metadata tags
-- ==============================================================================

-- Step A: Ensure required tables and columns exist (Self-healing DDL)
CREATE TABLE IF NOT EXISTS public.announcement_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    announcement_id UUID NOT NULL,
    scope TEXT NOT NULL DEFAULT 'global',
    file_name TEXT NOT NULL,
    display_name TEXT,
    file_url TEXT NOT NULL,
    file_type TEXT,
    file_size BIGINT,
    created_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.suggestion_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    suggestion_id UUID NOT NULL REFERENCES public.suggestions(id) ON DELETE CASCADE,
    file_url TEXT NOT NULL,
    file_name TEXT NOT NULL,
    file_type TEXT,
    file_size INTEGER,
    created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.suggestions ADD COLUMN IF NOT EXISTS suggestion_type TEXT DEFAULT 'general';
ALTER TABLE public.suggestions ADD COLUMN IF NOT EXISTS has_attachment BOOLEAN DEFAULT FALSE;

ALTER TABLE public.announcements_global ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN DEFAULT FALSE;
ALTER TABLE public.announcements_global ADD COLUMN IF NOT EXISTS announcement_type TEXT DEFAULT 'general';
ALTER TABLE public.announcements_global ADD COLUMN IF NOT EXISTS payload JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.announcements_global ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE public.announcements_class ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN DEFAULT FALSE;
ALTER TABLE public.announcements_class ADD COLUMN IF NOT EXISTS announcement_type TEXT DEFAULT 'general';
ALTER TABLE public.announcements_class ADD COLUMN IF NOT EXISTS payload JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.announcements_class ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE public.absence_records ADD COLUMN IF NOT EXISTS student_id UUID;
-- Ensure privilege escalation trigger is active in case a previous aborted run left it off
DO $$
BEGIN
  ALTER TABLE public.users ENABLE TRIGGER trg_prevent_user_privilege_escalation;
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

-- Step B: Populate Data
DO $$
DECLARE
  v_user RECORD;
  v_school_id UUID;
  v_user_id UUID;
  v_admin_id UUID;
  v_class_id UUID;
  v_academic_year_id UUID;
  v_semester_id UUID;
  v_enrollment_id UUID;

  -- Subject Offering IDs
  v_subj_id UUID;
  v_so_math UUID;
  v_so_phys UUID;
  v_so_svt UUID;
  v_so_info UUID;
  v_so_philo UUID;
  v_so_fr UUID;

  v_ann_id UUID;
  v_sugg_id UUID;
BEGIN
  -- Enable bypass configuration
  PERFORM set_config('app.bypass_privilege_check', 'on', true);

  -- 1. Identify Student Nour and her existing school
  SELECT id, school_id, full_name, student_code INTO v_user 
  FROM public.users WHERE LOWER(email) = 'nour.new06@school.tn' LIMIT 1;

  IF v_user.id IS NOT NULL THEN
    v_user_id := v_user.id;
    IF v_user.school_id IS NOT NULL THEN
      v_school_id := v_user.school_id;
    END IF;
  ELSE
    SELECT id INTO v_user_id FROM auth.users WHERE LOWER(email) = 'nour.new06@school.tn' LIMIT 1;
  END IF;

  -- 2. Identify or Create Pythagore School if not already set on Nour
  IF v_school_id IS NULL THEN
    SELECT id INTO v_school_id 
    FROM public.schools 
    WHERE LOWER(name) LIKE '%pythagore%' 
       OR code = 'demo' 
       OR LOWER(email) LIKE '%pythagore%'
    ORDER BY created_at DESC LIMIT 1;

    IF v_school_id IS NULL THEN
      INSERT INTO public.schools (name, code, email, phone, address, primary_color, secondary_color, is_active)
      VALUES ('Lycée Pilote Pythagore', 'pythagore', 'contact@pythagore.tn', '+216 71 888 999', 'Avenue Habib Bourguiba, Tunis', '#2563EB', '#0D1321', TRUE)
      RETURNING id INTO v_school_id;
    END IF;
  END IF;

  -- 3. Ensure Student Profile exists and has correct info
  IF v_user.id IS NULL THEN
    v_user_id := COALESCE(v_user_id, gen_random_uuid());
    INSERT INTO public.users (id, school_id, role, full_name, email, phone, student_code, date_of_birth, address)
    VALUES (
      v_user_id,
      v_school_id,
      'student',
      'Nour El Houda Khalil',
      'nour.new06@school.tn',
      '+216 98 765 432',
      'BAC-2026-006',
      '2006-04-18',
      'El Menzah 9, Tunis'
    );
  ELSE
    UPDATE public.users 
    SET full_name = 'Nour El Houda Khalil',
        student_code = COALESCE(student_code, 'BAC-2026-006')
    WHERE id = v_user_id;
  END IF;

  -- 4. Identify an Admin (using role::text to avoid enum cast errors)
  SELECT id INTO v_admin_id 
  FROM public.users 
  WHERE school_id = v_school_id AND role::text IN ('admin', 'super_admin', 'owner', 'staff') 
  ORDER BY created_at ASC 
  LIMIT 1;

  IF v_admin_id IS NULL THEN
    SELECT id INTO v_admin_id 
    FROM public.users 
    WHERE role::text IN ('admin', 'super_admin', 'owner', 'staff') 
    ORDER BY created_at ASC 
    LIMIT 1;
  END IF;
  IF v_admin_id IS NULL THEN
    v_admin_id := v_user_id;
  END IF;

  -- 4. Academic Year & Semester
  SELECT id INTO v_academic_year_id FROM public.academic_years WHERE school_id = v_school_id AND is_current = TRUE LIMIT 1;
  IF v_academic_year_id IS NULL THEN
    SELECT id INTO v_academic_year_id FROM public.academic_years WHERE school_id = v_school_id LIMIT 1;
  END IF;
  IF v_academic_year_id IS NULL THEN
    INSERT INTO public.academic_years (school_id, name, start_date, end_date, is_current)
    VALUES (v_school_id, '2025-2026', '2025-09-15', '2026-06-30', TRUE)
    RETURNING id INTO v_academic_year_id;
  END IF;

  SELECT id INTO v_semester_id FROM public.semesters WHERE school_id = v_school_id AND number = 1 LIMIT 1;
  IF v_semester_id IS NULL THEN
    INSERT INTO public.semesters (school_id, academic_year_id, name, number, start_date, end_date)
    VALUES (v_school_id, v_academic_year_id, 'Semestre 1', 1, CURRENT_DATE - INTERVAL '120 days', CURRENT_DATE + INTERVAL '90 days')
    RETURNING id INTO v_semester_id;
  ELSE
    UPDATE public.semesters
    SET start_date = LEAST(start_date, CURRENT_DATE - INTERVAL '120 days'),
        end_date = GREATEST(end_date, CURRENT_DATE + INTERVAL '90 days')
    WHERE id = v_semester_id;
  END IF;

  -- 5. Class & Enrollment
  SELECT class_id, id INTO v_class_id, v_enrollment_id FROM public.enrollments WHERE user_id = v_user_id LIMIT 1;
  IF v_class_id IS NULL THEN
    SELECT id INTO v_class_id FROM public.classes WHERE school_id = v_school_id LIMIT 1;
    IF v_class_id IS NULL THEN
      INSERT INTO public.classes (school_id, name, level, year, section)
      VALUES (v_school_id, 'Bac Sciences Expérimentales 1', 'Baccalauréat', 4, 'Sciences Expérimentales')
      RETURNING id INTO v_class_id;
    END IF;

    INSERT INTO public.enrollments (id, user_id, class_id, academic_year_id)
    VALUES (gen_random_uuid(), v_user_id, v_class_id, v_academic_year_id)
    RETURNING id INTO v_enrollment_id;
  END IF;

  -- 6. Ensure Subjects & Offerings for Absences (Robust against existing subjects)
  -- Maths
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'MATH' OR LOWER(name) LIKE '%math%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Mathématiques', 'MATH')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_math FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_math IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 4.0, 56, 4.0, 0)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_math;
    IF v_so_math IS NULL THEN
      SELECT id INTO v_so_math FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- Physique
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'PHYS' OR LOWER(name) LIKE '%phys%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Sciences Physiques', 'PHYS')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_phys FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_phys IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 4.0, 56, 3.0, 1.5)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_phys;
    IF v_so_phys IS NULL THEN
      SELECT id INTO v_so_phys FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- SVT
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'SVT' OR LOWER(name) LIKE '%svt%' OR LOWER(name) LIKE '%vie%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Sciences de la Vie et de la Terre', 'SVT')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_svt FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_svt IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 3.0, 42, 2.0, 1.5)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_svt;
    IF v_so_svt IS NULL THEN
      SELECT id INTO v_so_svt FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- Informatique
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'INFO' OR LOWER(name) LIKE '%info%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Informatique & Algorithmique', 'INFO')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_info FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_info IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 2.0, 28, 1.0, 1.5)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_info;
    IF v_so_info IS NULL THEN
      SELECT id INTO v_so_info FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- Philosophie
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'PHILO' OR LOWER(name) LIKE '%philo%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Philosophie', 'PHILO')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_philo FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_philo IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 2.0, 28, 2.0, 0)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_philo;
    IF v_so_philo IS NULL THEN
      SELECT id INTO v_so_philo FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- Français
  SELECT id INTO v_subj_id FROM public.subjects WHERE school_id = v_school_id AND (code = 'FR' OR LOWER(name) LIKE '%fran%') LIMIT 1;
  IF v_subj_id IS NULL THEN
    INSERT INTO public.subjects (school_id, name, code)
    VALUES (v_school_id, 'Français', 'FR')
    ON CONFLICT (school_id, code) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_subj_id;
  END IF;
  SELECT id INTO v_so_fr FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
  IF v_so_fr IS NULL THEN
    INSERT INTO public.subject_offerings (school_id, semester_id, class_id, subject_id, coefficient, total_hours, weekly_ci_hours, weekly_tp_hours)
    VALUES (v_school_id, v_semester_id, v_class_id, v_subj_id, 2.0, 28, 2.0, 0)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_so_fr;
    IF v_so_fr IS NULL THEN
      SELECT id INTO v_so_fr FROM public.subject_offerings WHERE class_id = v_class_id AND subject_id = v_subj_id LIMIT 1;
    END IF;
  END IF;

  -- ============================================================================
  -- 7. CLEAN PREVIOUS SEEDED DEMO DATA FOR THIS STUDENT/SCHOOL
  -- ============================================================================
  DELETE FROM public.absence_records WHERE enrollment_id = v_enrollment_id OR student_id = v_user_id;
  DELETE FROM public.suggestions WHERE student_id = v_user_id;
  DELETE FROM public.documents WHERE school_id = v_school_id AND (description LIKE '%[Student:%' OR uploaded_by = v_admin_id);
  DELETE FROM public.announcements_global WHERE school_id = v_school_id;
  DELETE FROM public.announcements_class WHERE school_id = v_school_id OR class_id = v_class_id;
  DELETE FROM public.announcement_attachments WHERE announcement_id NOT IN (
    SELECT id FROM public.announcements_global UNION SELECT id FROM public.announcements_class
  );

  -- ============================================================================
  -- 8. INSERT 10 GLOBAL NOTIFICATIONS (announcements_global)
  -- ============================================================================
  -- 1: Cérémonie d'Excellence (Party / Celebration - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Cérémonie d''Excellence',
    'La direction a le plaisir de convier les élèves distingués et leurs familles à la Cérémonie d''Excellence ce samedi 14 mars à 10h00.',
    TRUE, TRUE, 'party',
    TRUE, 'https://images.unsplash.com/photo-1523240795612-9a054b0db644?w=800', 'ceremonie_affiche.jpg',
    NOW() - INTERVAL '2 hours', v_admin_id, NOW() - INTERVAL '2 hours'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'ceremonie_affiche.jpg', 'Affiche officielle de l''événement.jpg', 'https://images.unsplash.com/photo-1523240795612-9a054b0db644?w=800', 'image/jpeg', 1450000);

  -- 2: Bac Blanc 2026 (Exam - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Bac Blanc 2026',
    'Consultez le calendrier complet des épreuves du Bac Blanc session Mars. Présentation de la carte d''élève obligatoire.',
    TRUE, FALSE, 'exam',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'calendrier_bac_blanc.pdf',
    NOW() - INTERVAL '6 hours', v_admin_id, NOW() - INTERVAL '6 hours'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'calendrier_bac_blanc.pdf', 'Planning officiel des examens.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 850000);

  -- 3: Nouveau Labo IA (General - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Nouveau Labo IA',
    'Ouverture du laboratoire dédié à l''algorithmique avancée et à l''intelligence artificielle avec 24 postes de travail haute performance.',
    FALSE, FALSE, 'general',
    TRUE, 'https://images.unsplash.com/photo-1581092160607-ee22621dd758?w=800', 'nouveau_labo_ia.jpg',
    NOW() - INTERVAL '1 day', v_admin_id, NOW() - INTERVAL '1 day'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'nouveau_labo_ia.jpg', 'Photos du laboratoire high-tech.jpg', 'https://images.unsplash.com/photo-1581092160607-ee22621dd758?w=800', 'image/jpeg', 2100000);

  -- 4: Horaires Médiathèque (Reminder - Text only)
  INSERT INTO public.announcements_global (
    school_id, title, body, is_important, is_pinned, announcement_type, published_at, created_by, created_at
  ) VALUES (
    v_school_id,
    'Horaires Médiathèque',
    'Durant les révisions, la médiathèque est ouverte jusqu''à 19h30 en semaine et le samedi de 08h30 à 13h00.',
    FALSE, FALSE, 'reminder', NOW() - INTERVAL '2 days', v_admin_id, NOW() - INTERVAL '2 days'
  );

  -- 5: Olympiades 2026 (Exam - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Olympiades 2026',
    'Inscriptions ouvertes pour les Olympiades régionales de Mathématiques et de Sciences. Téléchargez le dossier de participation.',
    TRUE, FALSE, 'exam',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'guide_olympiades.pdf',
    NOW() - INTERVAL '3 days', v_admin_id, NOW() - INTERVAL '3 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'guide_olympiades.pdf', 'Dossier de candidature & Modalités.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 1200000);

  -- 6: Forum Orientation (Party - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Forum Orientation',
    'Rencontrez les représentants des universités, classes prépas et facultés lors de la journée portes ouvertes sur le campus.',
    FALSE, FALSE, 'party',
    TRUE, 'https://images.unsplash.com/photo-1541339907198-e08756dedf3f?w=800', 'forum_orientation.jpg',
    NOW() - INTERVAL '4 days', v_admin_id, NOW() - INTERVAL '4 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'forum_orientation.jpg', 'Affiche du forum orientation.jpg', 'https://images.unsplash.com/photo-1541339907198-e08756dedf3f?w=800', 'image/jpeg', 1850000);

  -- 7: Sortie Club Robotique (Trip - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Sortie Club Robotique',
    'Excursion scientifique à la Cité des Sciences pour la compétition nationale de robotique lycéenne. Départ à 08h00 en bus.',
    FALSE, FALSE, 'trip',
    TRUE, 'https://images.unsplash.com/photo-1526778548025-fa2f459cd5c1?w=800', 'excursion_robotique.jpg',
    NOW() - INTERVAL '5 days', v_admin_id, NOW() - INTERVAL '5 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'excursion_robotique.jpg', 'Planning de la journée découverte.jpg', 'https://images.unsplash.com/photo-1526778548025-fa2f459cd5c1?w=800', 'image/jpeg', 1300000);

  -- 8: Badge Numérique (Reminder - Text only)
  INSERT INTO public.announcements_global (
    school_id, title, body, is_important, is_pinned, announcement_type, published_at, created_by, created_at
  ) VALUES (
    v_school_id,
    'Badge Numérique',
    'Rappel : Le port du badge ou la présentation du QR code d''accès sur l''application est obligatoire à chaque entrée du campus.',
    TRUE, FALSE, 'reminder', NOW() - INTERVAL '6 days', v_admin_id, NOW() - INTERVAL '6 days'
  );

  -- 9: Frais de Scolarité T2 (Payment - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_global (
    id, school_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id,
    'Frais de Scolarité T2',
    'L''échéancier des frais de scolarité et de demi-pension pour le 2ème trimestre est téléchargeable ci-joint.',
    FALSE, FALSE, 'payment',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'bordereau_paiement_t2.pdf',
    NOW() - INTERVAL '7 days', v_admin_id, NOW() - INTERVAL '7 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'global', 'bordereau_paiement_t2.pdf', 'Bordereau de paiement 2e trimestre.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 640000);

  -- 10: Vacances de Printemps (Closure - Text only)
  INSERT INTO public.announcements_global (
    school_id, title, body, is_important, is_pinned, announcement_type, published_at, created_by, created_at
  ) VALUES (
    v_school_id,
    'Vacances de Printemps',
    'Interruption des cours le samedi à 13h00 et reprise le lundi suivant à 08h00. Bon repos studieux !',
    FALSE, FALSE, 'closure', NOW() - INTERVAL '9 days', v_admin_id, NOW() - INTERVAL '9 days'
  );

  -- ============================================================================
  -- 9. INSERT 5 CLASS MESSAGES (announcements_class - Whole Class)
  -- ============================================================================
  -- Class Message 1: Devoir de Synthèse Maths (Exam - Pinned with PDF)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Devoir de Synthèse Maths',
    'Le DS N°2 portera sur les Nombres Complexes et Suites. Préparez la fiche d''exercices types ci-jointe pour mardi.',
    TRUE, TRUE, 'exam',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'sujet_revision_maths.pdf',
    NOW() - INTERVAL '3 hours', v_admin_id, NOW() - INTERVAL '3 hours'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'sujet_revision_maths.pdf', 'Fiche d''exercices de synthèse.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 1100000);

  -- Class Message 2: Rappels TP Chimie (Reminder - Text only)
  INSERT INTO public.announcements_class (
    school_id, class_id, title, body, is_important, is_pinned, announcement_type, published_at, created_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Rappels TP Chimie',
    'Port de la blouse blanche obligatoire ce jeudi en laboratoire 14 pour la séance de titrage pH-métrique.',
    TRUE, FALSE, 'reminder', NOW() - INTERVAL '12 hours', v_admin_id, NOW() - INTERVAL '12 hours'
  );

  -- Class Message 3: Schéma Bilan SVT (General - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Schéma Bilan SVT',
    'Retrouvez le schéma synthétique projeté en cours sur la transcription génétique et la synthèse des protéines.',
    FALSE, FALSE, 'general',
    TRUE, 'https://images.unsplash.com/photo-1532094349884-543bc11b234d?w=800', 'schema_genetique_svt.jpg',
    NOW() - INTERVAL '1 day', v_admin_id, NOW() - INTERVAL '1 day'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'schema_genetique_svt.jpg', 'Schéma haute résolution SVT.jpg', 'https://images.unsplash.com/photo-1532094349884-543bc11b234d?w=800', 'image/jpeg', 1600000);

  -- Class Message 4: Changement de Salle (Room Change - Text only)
  INSERT INTO public.announcements_class (
    school_id, class_id, title, body, is_important, is_pinned, announcement_type, published_at, created_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Changement de Salle',
    'Le cours de Philosophie de jeudi 10h-12h est déplacé en Salle B-204 (aile est).',
    FALSE, FALSE, 'room_change', NOW() - INTERVAL '2 days', v_admin_id, NOW() - INTERVAL '2 days'
  );

  -- Class Message 5: Mini-Projet Python (Reminder - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Mini-Projet Python',
    'Cahier des charges du projet d''algorithmique disponible en pièce jointe. Remise des binômes avant vendredi.',
    FALSE, FALSE, 'reminder',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'cahier_charges_python.pdf',
    NOW() - INTERVAL '4 days', v_admin_id, NOW() - INTERVAL '4 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'cahier_charges_python.pdf', 'Cahier des charges Python.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 920000);

  -- ============================================================================
  -- 10. INSERT 5 DIRECT STUDENT MESSAGES (Targeted to Nour)
  -- ============================================================================
  -- Direct 1: Félicitations du Conseil (Reminder - Pinned)
  INSERT INTO public.announcements_class (
    school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    payload, published_at, created_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Félicitations du Conseil',
    'Chère Nour, le corps professoral salue votre investissement exemplaire et votre 18.75/20 au devoir de Mathématiques. Bravo !',
    TRUE, TRUE, 'reminder',
    jsonb_build_object('target_student_id', v_user_id),
    NOW() - INTERVAL '4 hours', v_admin_id, NOW() - INTERVAL '4 hours'
  );

  -- Direct 2: Sélection Olympiades (Exam - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, payload, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Sélection Olympiades',
    'Nour, vous êtes sélectionnée pour représenter le lycée à la phase régionale des Olympiades. Votre convocation nominative est ci-jointe.',
    TRUE, FALSE, 'exam',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'convocation_olympiades.pdf',
    jsonb_build_object('target_student_id', v_user_id),
    NOW() - INTERVAL '1 day', v_admin_id, NOW() - INTERVAL '1 day'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'convocation_olympiades.pdf', 'Convocation nominative officielle.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 480000);

  -- Direct 3: Certificat Validé (Reminder - Text only)
  INSERT INTO public.announcements_class (
    school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    payload, published_at, created_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Certificat Validé',
    'Votre justificatif médical pour la séance du 12 février a été enregistré et validé par la vie scolaire.',
    FALSE, FALSE, 'reminder',
    jsonb_build_object('target_student_id', v_user_id),
    NOW() - INTERVAL '2 days', v_admin_id, NOW() - INTERVAL '2 days'
  );

  -- Direct 4: Entretien Orientation (Convocation - PDF Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, payload, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Entretien Orientation',
    'Nour, votre entretien d''orientation individualisé est fixé ce mardi à 14h30 au bureau 12. Guide préparatoire ci-joint.',
    FALSE, FALSE, 'convocation_parents',
    TRUE, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'dossier_orientation.pdf',
    jsonb_build_object('target_student_id', v_user_id),
    NOW() - INTERVAL '4 days', v_admin_id, NOW() - INTERVAL '4 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'dossier_orientation.pdf', 'Guide préparatoire filières prépas.pdf', 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'application/pdf', 720000);

  -- Direct 5: Régularisation Badge (Avertissement - Picture Attached)
  v_ann_id := gen_random_uuid();
  INSERT INTO public.announcements_class (
    id, school_id, class_id, title, body, is_important, is_pinned, announcement_type,
    has_attachment, attachment_url, attachment_name, payload, published_at, created_by, created_at
  ) VALUES (
    v_ann_id, v_school_id, v_class_id,
    'Régularisation Badge',
    'Merci de transmettre votre photo d''identité numérique pour rééditer votre badge d''accès à la cantine et médiathèque.',
    FALSE, FALSE, 'avertissement',
    TRUE, 'https://images.unsplash.com/photo-1544717305-2782549b5136?w=800', 'modele_photo_badge.jpg',
    jsonb_build_object('target_student_id', v_user_id),
    NOW() - INTERVAL '6 days', v_admin_id, NOW() - INTERVAL '6 days'
  );
  INSERT INTO public.announcement_attachments (announcement_id, scope, file_name, display_name, file_url, file_type, file_size)
  VALUES (v_ann_id, 'class', 'modele_photo_badge.jpg', 'Exemple cadrage photo d''identité.jpg', 'https://images.unsplash.com/photo-1544717305-2782549b5136?w=800', 'image/jpeg', 520000);

  -- ============================================================================
  -- 11. INSERT 10 SUGGESTIONS WRITTEN BY NOUR (with Replies & Attachments)
  -- ============================================================================
  -- Suggestion 1: Bornes de Recharge PC (Replied + Photo)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Bornes de Recharge PC',
    'Bonjour, les prises actuelles à la bibliothèque sont insuffisantes pour nos ordinateurs portables de codage. Serait-il possible d''ajouter des multiprises sur les tables centrales ?',
    'replied', 'facility', TRUE,
    'https://images.unsplash.com/photo-1521587760476-6c12a4b040da?w=800', 'photo_tables_bibliotheque.jpg',
    NOW() - INTERVAL '1 day', NOW() - INTERVAL '1 day'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://images.unsplash.com/photo-1521587760476-6c12a4b040da?w=800', 'photo_tables_bibliotheque.jpg', 'image/jpeg', 1200000);
  INSERT INTO public.suggestion_replies (school_id, suggestion_id, admin_id, message, created_at)
  VALUES (v_school_id, v_sugg_id, v_admin_id, 'Bonjour Nour. Proposition validée ! L''équipe technique installera 6 goulottes électriques avec ports USB et prises la semaine prochaine.', NOW() - INTERVAL '18 hours');

  -- Suggestion 2: Club Débats & Éloquence (Replied + PDF)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Club Débats & Éloquence',
    'Je propose la création d''un atelier hebdomadaire de rhétorique et débat d''idées pour préparer les épreuves orales du baccalauréat.',
    'replied', 'academic', TRUE,
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'statuts_club_debat.pdf',
    NOW() - INTERVAL '3 days', NOW() - INTERVAL '2 days'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'statuts_club_debat.pdf', 'application/pdf', 650000);
  INSERT INTO public.suggestion_replies (school_id, suggestion_id, admin_id, message, created_at)
  VALUES (v_school_id, v_sugg_id, v_admin_id, 'Excellente initiative ! La salle Polyvalente vous sera réservée chaque mercredi à 15h30 sous le parrainage de Mme Ben Amor.', NOW() - INTERVAL '2 days');

  -- Suggestion 3: Horaires Salle d'Étude (Replied)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Horaires Salle d''Étude',
    'Serait-il possible de laisser la salle de révision ouverte jusqu''à 18h le samedi durant la période des examens ?',
    'replied', 'schedule', FALSE,
    NOW() - INTERVAL '5 days', NOW() - INTERVAL '4 days'
  );
  INSERT INTO public.suggestion_replies (school_id, suggestion_id, admin_id, message, created_at)
  VALUES (v_school_id, v_sugg_id, v_admin_id, 'Accordé ! Un surveillant assurera l''accueil des élèves jusqu''à 17h30 chaque samedi.', NOW() - INTERVAL '4 days');

  -- Suggestion 4: Bancs dans la Cour (Replied + Photo)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Bancs dans la Cour',
    'Installer des bancs en bois sous les eucalyptus dans la grande cour permettrait aux élèves de se reposer à l''ombre.',
    'replied', 'facility', TRUE,
    'https://images.unsplash.com/photo-1519331379826-f10be5486c6f?w=800', 'photo_cour_lycee.jpg',
    NOW() - INTERVAL '7 days', NOW() - INTERVAL '6 days'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://images.unsplash.com/photo-1519331379826-f10be5486c6f?w=800', 'photo_cour_lycee.jpg', 'image/jpeg', 1800000);
  INSERT INTO public.suggestion_replies (school_id, suggestion_id, admin_id, message, created_at)
  VALUES (v_school_id, v_sugg_id, v_admin_id, 'Le projet a été voté au conseil d''établissement. La pose des bancs débutera début avril.', NOW() - INTERVAL '6 days');

  -- Suggestion 5: Gestion du Stress Bac (Replied)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Gestion du Stress Bac',
    'Pourrait-on organiser un atelier de relaxation et de préparation mentale avec la psychologue scolaire ?',
    'replied', 'academic', FALSE,
    NOW() - INTERVAL '9 days', NOW() - INTERVAL '8 days'
  );
  INSERT INTO public.suggestion_replies (school_id, suggestion_id, admin_id, message, created_at)
  VALUES (v_school_id, v_sugg_id, v_admin_id, 'Très bonne idée Nour. Deux séances ont été planifiées les mardis 24 et 31 mars à 16h.', NOW() - INTERVAL '8 days');

  -- Suggestion 6: Tablettes Graphiques (Read)
  INSERT INTO public.suggestions (
    school_id, student_id, subject, message, status, suggestion_type, has_attachment, created_at, updated_at
  ) VALUES (
    v_school_id, v_user_id,
    'Tablettes Graphiques',
    'Avoir des tablettes graphiques en libre service pour la géométrie dans l''espace et les schémas SVT.',
    'read', 'equipment', FALSE,
    NOW() - INTERVAL '11 days', NOW() - INTERVAL '10 days'
  );

  -- Suggestion 7: Fruits Frais Cafétéria (Read + Photo)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Fruits Frais Cafétéria',
    'Proposer des pommes, bananes et fruits secs à la cafétéria en alternative aux viennoiseries.',
    'read', 'catering', TRUE,
    'https://images.unsplash.com/photo-1498837167922-ddd27525d352?w=800', 'fruits_cafeteria.jpg',
    NOW() - INTERVAL '14 days', NOW() - INTERVAL '12 days'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://images.unsplash.com/photo-1498837167922-ddd27525d352?w=800', 'fruits_cafeteria.jpg', 'image/jpeg', 1350000);

  -- Suggestion 8: Journal Scientifique (Sent + PDF)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Journal Scientifique',
    'Nous aimerions publier une gazette scientifique mensuelle rédigée par les lycéens (IA, physique, médecine).',
    'sent', 'academic', TRUE,
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'sommaire_gazette.pdf',
    NOW() - INTERVAL '16 days', NOW() - INTERVAL '16 days'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf', 'sommaire_gazette.pdf', 'application/pdf', 540000);

  -- Suggestion 9: Tri Sélectif Lycée (Sent + Photo)
  v_sugg_id := gen_random_uuid();
  INSERT INTO public.suggestions (
    id, school_id, student_id, subject, message, status, suggestion_type, has_attachment,
    attachment_url, attachment_name, created_at, updated_at
  ) VALUES (
    v_sugg_id, v_school_id, v_user_id,
    'Tri Sélectif Lycée',
    'Installation de bacs de collecte séparés pour le papier et les bouteilles plastique dans chaque couloir.',
    'sent', 'environment', TRUE,
    'https://images.unsplash.com/photo-1532996122724-e3c354a0b15b?w=800', 'bacs_tri_selectif.jpg',
    NOW() - INTERVAL '18 days', NOW() - INTERVAL '18 days'
  );
  INSERT INTO public.suggestion_attachments (suggestion_id, file_url, file_name, file_type, file_size)
  VALUES (v_sugg_id, 'https://images.unsplash.com/photo-1532996122724-e3c354a0b15b?w=800', 'bacs_tri_selectif.jpg', 'image/jpeg', 1100000);

  -- Suggestion 10: Permanence Révisions (Sent)
  INSERT INTO public.suggestions (
    school_id, student_id, subject, message, status, suggestion_type, has_attachment, created_at, updated_at
  ) VALUES (
    v_school_id, v_user_id,
    'Permanence Révisions',
    'Une permanence d''une heure avec nos enseignants de sciences la semaine avant les examens pour éclaircir les points difficiles.',
    'sent', 'academic', FALSE,
    NOW() - INTERVAL '21 days', NOW() - INTERVAL '21 days'
  );

  -- ============================================================================
  -- 12. INSERT DIVERSE & ACTIVE ABSENCE RECORDS FOR NOUR
  -- ============================================================================
  -- Record 1: Maths - 2h - CI - Justified (Certificat médical)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_math,
    CURRENT_DATE - INTERVAL '10 days',
    2.0, 'CI',
    'Certificat médical Dr. Trabelsi - Repos prescrit (grippe saisonnière)',
    TRUE, NOW() - INTERVAL '10 days'
  );

  -- Record 2: Physique - 1.5h - TP - Justified (Dentiste)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_phys,
    CURRENT_DATE - INTERVAL '18 days',
    1.5, 'TP',
    'Rendez-vous médical dentaire urgent - Justificatif visé par l''administration',
    TRUE, NOW() - INTERVAL '18 days'
  );

  -- Record 3: Informatique - 2h - CI - NOT Justified (Transport)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_info,
    CURRENT_DATE - INTERVAL '26 days',
    2.0, 'CI',
    'Absence non justifiée (retard de bus / panne de transport urbain)',
    FALSE, NOW() - INTERVAL '26 days'
  );

  -- Record 4: Philosophie - 2h - CI - Justified (Convocation)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_philo,
    CURRENT_DATE - INTERVAL '34 days',
    2.0, 'CI',
    'Convocation administrative officielle pour démarche de passeport',
    TRUE, NOW() - INTERVAL '34 days'
  );

  -- Record 5: SVT - 1.5h - TP - NOT Justified (Absence constatée)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_svt,
    CURRENT_DATE - INTERVAL '44 days',
    1.5, 'TP',
    'Absence non justifiée à la première heure de travaux pratiques',
    FALSE, NOW() - INTERVAL '44 days'
  );

  -- Record 6: Français - 2h - CI - Justified (Concours)
  INSERT INTO public.absence_records (
    school_id, enrollment_id, student_id, subject_offering_id, date, hours_absent, session_type, reason, justified, created_at
  ) VALUES (
    v_school_id, v_enrollment_id, v_user_id, v_so_fr,
    CURRENT_DATE - INTERVAL '58 days',
    2.0, 'CI',
    'Représentation du lycée au Concours Régional d''Éloquence et Poésie',
    TRUE, NOW() - INTERVAL '58 days'
  );

  -- ============================================================================
  -- 13. INSERT 10 OFFICIAL RECEIVED DOCUMENTS FOR NOUR
  -- ============================================================================
  -- Doc 1: Relevé de Notes (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Relevé de Notes Officiel — 1er Trimestre 2025/2026',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Semestre: 1] [Type: releve_notes] Relevé trimestriel officiel avec rang et moyenne générale certifiée par le conseil de classe.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Releve_Notes_T1_Nour_Khalil.pdf', 840000, 'application/pdf', v_admin_id, NOW() - INTERVAL '1 day'
  );

  -- Doc 2: Attestation de Scolarité (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Attestation de Scolarité & d''Assiduité 2025-2026',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Type: attestation] Document officiel attestant de l''inscription régulière en classe de Baccalauréat.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Attestation_Scolarite_2025_2026.pdf', 450000, 'application/pdf', v_admin_id, NOW() - INTERVAL '2 days'
  );

  -- Doc 3: Certificat d'Inscription (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Certificat d''Inscription & Matricule National',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Type: certificat] Certificat d''immatriculation au registre national du Ministère de l''Éducation.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Certificat_Inscription_National.pdf', 520000, 'application/pdf', v_admin_id, NOW() - INTERVAL '4 days'
  );

  -- Doc 4: Carte d'Élève Numérique (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Carte d''Élève Numérique — Lycée Pilote Pythagore',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Type: carte_etudiant] Carte scolaire officielle avec QR code de contrôle d''accès et identifiant sécurisé.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Carte_Eleve_Numerique_Nour.pdf', 680000, 'application/pdf', v_admin_id, NOW() - INTERVAL '6 days'
  );

  -- Doc 5: Planning des Examens (Class-wide)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Planning & Répartition des Épreuves de Synthèse S1',
    '[Semestre: 1] [Type: planning] Tableau des horaires de passage, numéros de table et consignes sanitaires.',
    'exams',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Planning_Synthese_S1_BacSc.pdf', 730000, 'application/pdf', v_admin_id, NOW() - INTERVAL '8 days'
  );

  -- Doc 6: Règlement Intérieur (School-wide)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, NULL,
    'Règlement Intérieur & Charte de Vie Scolaire 2025/2026',
    '[Type: reglement] Charte officielle des droits, devoirs et valeurs républicaines au sein de l''établissement.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Reglement_Interieur_Pythagore.pdf', 1150000, 'application/pdf', v_admin_id, NOW() - INTERVAL '10 days'
  );

  -- Doc 7: Fascicule de Révision Maths (Class-wide)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Fascicule de Cours & Exercices Corrigés — Mathématiques',
    '[Semestre: 1] [Type: courses] Recueil complet d''annales et résumés de cours rédigés par l''équipe pédagogique.',
    'courses',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Fascicule_Maths_Bac_Sciences.pdf', 2400000, 'application/pdf', v_admin_id, NOW() - INTERVAL '12 days'
  );

  -- Doc 8: Guide des Épreuves du Baccalauréat (Class-wide)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Guide Officiel & Coefficients des Épreuves du Baccalauréat',
    '[Type: exams] Barèmes officiels, durées des épreuves et coefficients par matière pour la session 2026.',
    'exams',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Guide_Epreuves_Bac_2026.pdf', 960000, 'application/pdf', v_admin_id, NOW() - INTERVAL '14 days'
  );

  -- Doc 9: Convention de Stage / PFE (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Convention de Stage d''Immersion Scientifique en Laboratoire',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Type: stage_pfe] Convention tripartite pour le stage d''observation au Centre National de Recherche.',
    'other',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Convention_Stage_Nour_Khalil.pdf', 580000, 'application/pdf', v_admin_id, NOW() - INTERVAL '16 days'
  );

  -- Doc 10: Bulletin Périodique d'Évaluation (Dedicated to Nour)
  INSERT INTO public.documents (
    school_id, class_id, title, description, category, file_url, file_name, file_size, mime_type, uploaded_by, created_at
  ) VALUES (
    v_school_id, v_class_id,
    'Bulletin Périodique d''Évaluation & Tableau d''Honneur',
    '[Student: ' || v_user_id || '|Nour El Houda Khalil|BAC-2026-006] [Semestre: 1] [Type: releve_notes] Félicitations du conseil d''orientation avec mention Très Bien.',
    'administrative',
    'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf',
    'Bulletin_Evaluation_Honneur_S1.pdf', 790000, 'application/pdf', v_admin_id, NOW() - INTERVAL '20 days'
  );

  RAISE NOTICE 'Demo data successfully generated for Nour (nour.new06@school.tn) at school %', v_school_id;
END $$;

-- Re-enable privilege escalation trigger
ALTER TABLE public.users ENABLE TRIGGER trg_prevent_user_privilege_escalation;
