-- ==============================================================================
-- Migration 065: Fix Broken Attachment URLs (.jpg -> ?w=800) & Metadata Sync
-- ==============================================================================
-- Fixes:
--   1. Seeded Unsplash URLs ending in `.jpg` returned HTTP 404. Restores `?w=800`
--      across announcements_global, announcements_class, announcement_attachments,
--      suggestions, suggestion_attachments, and documents (plus course_attachments
--      if present).
--   2. Backfills and maintains `attachment_url`, `attachment_name`, and
--      `has_attachment` on `announcements_global` and `announcements_class`
--      whenever rows in `announcement_attachments` change.
-- ==============================================================================

-- 1. Fix broken Unsplash .jpg URLs back to ?w=800
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'announcements_global' AND column_name = 'attachment_url') THEN
    UPDATE public.announcements_global
    SET attachment_url = regexp_replace(attachment_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE attachment_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'announcements_class' AND column_name = 'attachment_url') THEN
    UPDATE public.announcements_class
    SET attachment_url = regexp_replace(attachment_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE attachment_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'announcement_attachments' AND column_name = 'file_url') THEN
    UPDATE public.announcement_attachments
    SET file_url = regexp_replace(file_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE file_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'suggestions' AND column_name = 'attachment_url') THEN
    UPDATE public.suggestions
    SET attachment_url = regexp_replace(attachment_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE attachment_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'suggestion_attachments' AND column_name = 'file_url') THEN
    UPDATE public.suggestion_attachments
    SET file_url = regexp_replace(file_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE file_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'documents' AND column_name = 'file_url') THEN
    UPDATE public.documents
    SET file_url = regexp_replace(file_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE file_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;

  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'course_attachments' AND column_name = 'file_url') THEN
    UPDATE public.course_attachments
    SET file_url = regexp_replace(file_url, '^(https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+)\.jpg$', '\1?w=800')
    WHERE file_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$';
  END IF;
END $$;

-- 2. Trigger helper to keep announcement attachment metadata synchronized
CREATE OR REPLACE FUNCTION public.refresh_announcement_attachment_summary(
  p_announcement_id UUID,
  p_scope TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_first RECORD;
  v_is_class BOOLEAN;
BEGIN
  IF p_announcement_id IS NULL THEN
    RETURN;
  END IF;

  SELECT file_url, file_name
  INTO v_first
  FROM public.announcement_attachments
  WHERE announcement_id = p_announcement_id
  ORDER BY created_at ASC, id ASC
  LIMIT 1;

  v_is_class := (LOWER(COALESCE(p_scope, '')) IN ('class', 'student'));

  IF v_is_class THEN
    UPDATE public.announcements_class
    SET
      has_attachment = FOUND,
      attachment_url = CASE WHEN FOUND THEN v_first.file_url ELSE NULL END,
      attachment_name = CASE WHEN FOUND THEN v_first.file_name ELSE NULL END
    WHERE id = p_announcement_id;
  ELSE
    UPDATE public.announcements_global
    SET
      has_attachment = FOUND,
      attachment_url = CASE WHEN FOUND THEN v_first.file_url ELSE NULL END,
      attachment_name = CASE WHEN FOUND THEN v_first.file_name ELSE NULL END
    WHERE id = p_announcement_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_sync_announcement_attachments_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.refresh_announcement_attachment_summary(OLD.announcement_id, OLD.scope);
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' AND (OLD.announcement_id IS DISTINCT FROM NEW.announcement_id OR OLD.scope IS DISTINCT FROM NEW.scope) THEN
    PERFORM public.refresh_announcement_attachment_summary(OLD.announcement_id, OLD.scope);
  END IF;

  PERFORM public.refresh_announcement_attachment_summary(NEW.announcement_id, NEW.scope);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_announcement_attachments ON public.announcement_attachments;
CREATE TRIGGER trg_sync_announcement_attachments
  AFTER INSERT OR UPDATE OR DELETE ON public.announcement_attachments
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_sync_announcement_attachments_fn();

-- 3. Backfill parent announcement metadata from announcement_attachments
UPDATE public.announcements_global g
SET
  has_attachment = TRUE,
  attachment_url = a.file_url,
  attachment_name = COALESCE(NULLIF(g.attachment_name, ''), a.file_name)
FROM (
  SELECT DISTINCT ON (announcement_id) announcement_id, file_url, file_name
  FROM public.announcement_attachments
  WHERE scope = 'global'
  ORDER BY announcement_id, created_at ASC, id ASC
) a
WHERE g.id = a.announcement_id
  AND (
    g.has_attachment IS DISTINCT FROM TRUE
    OR g.attachment_url IS NULL
    OR g.attachment_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$'
  );

UPDATE public.announcements_class c
SET
  has_attachment = TRUE,
  attachment_url = a.file_url,
  attachment_name = COALESCE(NULLIF(c.attachment_name, ''), a.file_name)
FROM (
  SELECT DISTINCT ON (announcement_id) announcement_id, file_url, file_name
  FROM public.announcement_attachments
  WHERE scope IN ('class', 'student')
  ORDER BY announcement_id, created_at ASC, id ASC
) a
WHERE c.id = a.announcement_id
  AND (
    c.has_attachment IS DISTINCT FROM TRUE
    OR c.attachment_url IS NULL
    OR c.attachment_url ~ '^https://images\.unsplash\.com/photo-[a-zA-Z0-9-]+\.jpg$'
  );
