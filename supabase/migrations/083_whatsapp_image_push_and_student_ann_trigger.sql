-- ============================================================================
-- Migration 083: WhatsApp-Style Image Push Notifications + announcements_student trigger
-- Date: 2026-12-18
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_is_image_url(
  p_url TEXT,
  p_mime TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_clean TEXT;
BEGIN
  IF p_url IS NULL OR trim(p_url) = '' THEN
    RETURN FALSE;
  END IF;
  v_clean := split_part(split_part(lower(trim(p_url)), '?', 1), '#', 1);
  IF NOT (v_clean LIKE 'http://%' OR v_clean LIKE 'https://%') THEN
    RETURN FALSE;
  END IF;
  IF p_mime IS NOT NULL AND lower(trim(p_mime)) LIKE 'image/%' THEN
    RETURN TRUE;
  END IF;
  RETURN v_clean ~ '\.(png|jpg|jpeg|webp|gif|bmp|heic)$';
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_extract_first_image_url(
  p_primary_url TEXT,
  p_mime_type TEXT DEFAULT NULL,
  p_payload JSONB DEFAULT NULL,
  p_attachments JSONB DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_payload_url TEXT;
  v_item JSONB;
  v_att_url TEXT;
  v_att_mime TEXT;
BEGIN
  -- 1. Explicit image_url in JSONB payload
  IF p_payload IS NOT NULL THEN
    v_payload_url := NULLIF(trim(COALESCE(p_payload->>'image_url', p_payload->>'imageUrl', '')), '');
    IF v_payload_url IS NOT NULL AND public.fn_is_image_url(v_payload_url, NULL) THEN
      RETURN v_payload_url;
    END IF;
  END IF;

  -- 2. Primary attachment / file URL
  IF public.fn_is_image_url(p_primary_url, p_mime_type) THEN
    RETURN trim(p_primary_url);
  END IF;

  -- 3. Multi-attachment JSONB array (documents)
  IF p_attachments IS NOT NULL AND jsonb_typeof(p_attachments) = 'array' THEN
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_attachments)
    LOOP
      v_att_url := NULLIF(trim(COALESCE(v_item->>'file_url', v_item->>'fileUrl', v_item->>'url', '')), '');
      v_att_mime := NULLIF(trim(COALESCE(v_item->>'mime_type', v_item->>'file_type', v_item->>'mimeType', '')), '');
      IF public.fn_is_image_url(v_att_url, v_att_mime) THEN
        RETURN v_att_url;
      END IF;
    END LOOP;
  END IF;

  RETURN NULL;
END;
$$;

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
  v_image_url TEXT;
  v_school_id UUID;
  v_class_id UUID;
  v_target_student_id TEXT;
  v_user_ids JSONB := '[]'::jsonb;
  v_clean_desc TEXT;
  v_clean_title TEXT;
  v_att_count INT;
  v_payload JSONB;
  v_data JSONB;
  v_row_json JSONB;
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
    v_route := '/notifications?id=' || NEW.id::TEXT;
    v_school_id := NEW.school_id;
    v_image_url := public.fn_extract_first_image_url(NEW.attachment_url, NULL, NEW.payload, NULL);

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
    v_route := '/messages?id=' || NEW.id::TEXT;
    v_school_id := NEW.school_id;
    v_image_url := public.fn_extract_first_image_url(NEW.attachment_url, NULL, NEW.payload, NULL);
    IF v_target_student_id IS NOT NULL THEN
      v_user_ids := jsonb_build_array(v_target_student_id);
    ELSE
      v_class_id := NEW.class_id;
    END IF;

  ELSIF TG_TABLE_NAME = 'announcements_student' THEN
    v_row_json := to_jsonb(NEW);
    v_target_student_id := NULLIF(trim(COALESCE(v_row_json->>'student_id', v_row_json->'payload'->>'target_student_id', '')), '');
    IF v_target_student_id IS NULL THEN
      RETURN NEW;
    END IF;
    v_title := COALESCE(NULLIF(trim(v_row_json->>'title'), ''), 'Nouveau message personnel');
    v_body := COALESCE(NULLIF(trim(v_row_json->>'body'), ''), 'Nouveau message disponible');
    v_route := '/messages?id=' || NEW.id::TEXT;
    v_school_id := NULLIF(v_row_json->>'school_id', '')::UUID;
    v_user_ids := jsonb_build_array(v_target_student_id);
    v_image_url := public.fn_extract_first_image_url(
      v_row_json->>'attachment_url',
      NULL,
      v_row_json->'payload',
      NULL
    );

  ELSIF TG_TABLE_NAME = 'documents' THEN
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
    v_route := '/documents?id=' || NEW.id::TEXT;
    v_school_id := NEW.school_id;
    v_image_url := public.fn_extract_first_image_url(NEW.file_url, NEW.mime_type, NULL, NEW.attachments);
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
    v_amount_str := trim(to_char(COALESCE(NEW.amount, 0), 'FM999999990.##'));
    v_route := '/mon-solde';
    v_user_ids := jsonb_build_array(v_target_student_id);

    IF lower(COALESCE(NEW.status::TEXT, '')) = 'paid'
       AND (TG_OP = 'INSERT' OR lower(COALESCE(OLD.status::TEXT, '')) <> 'paid') THEN
      v_title := 'Paiement confirmé';
      v_body := 'Votre échéance de ' || v_amount_str || ' DT a été marquée comme payée.';
    ELSIF lower(COALESCE(NEW.status::TEXT, '')) = 'overdue'
          AND (TG_OP = 'INSERT' OR lower(COALESCE(OLD.status::TEXT, '')) <> 'overdue') THEN
      v_title := 'Échéance en retard';
      v_body := 'Une échéance de ' || v_amount_str || ' DT est en retard de paiement.';
    ELSE
      RETURN NEW;
    END IF;

  ELSIF TG_TABLE_NAME = 'timetable_slots' THEN
    SELECT so.class_id, COALESCE(NEW.school_id, so.school_id)
    INTO v_class_id, v_school_id
    FROM public.subject_offerings so
    WHERE so.id = COALESCE(NEW.subject_offering_id, OLD.subject_offering_id)
    LIMIT 1;

    IF v_class_id IS NULL THEN
      RETURN COALESCE(NEW, OLD);
    END IF;

    v_dedup_key := 'tt:' || v_class_id::TEXT || ':' || to_char(date_trunc('minute', now()), 'YYYYMMDDHH24MI');
    INSERT INTO public.push_dispatch_dedup(dedup_key)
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

  v_data := jsonb_build_object(
    'table', TG_TABLE_NAME,
    'record_id', COALESCE(NEW.id, OLD.id)::TEXT
  );
  IF v_image_url IS NOT NULL AND v_image_url <> '' THEN
    v_data := v_data || jsonb_build_object('image_url', v_image_url);
  END IF;

  v_payload := jsonb_build_object(
    'title', v_title,
    'body', v_body,
    'route', v_route,
    'imageUrl', v_image_url,
    'userIds', v_user_ids,
    'classId', v_class_id,
    'schoolId', v_school_id,
    'data', v_data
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

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'announcements_student'
  ) THEN
    DROP TRIGGER IF EXISTS trg_push_announcements_student ON public.announcements_student;
    CREATE TRIGGER trg_push_announcements_student
      AFTER INSERT ON public.announcements_student
      FOR EACH ROW
      EXECUTE FUNCTION public.fn_dispatch_push_notification();
  END IF;
END $$;
