-- ============================================================================
-- Migration 084: Dispatch rich image push even when an image URL is attached via UPDATE
-- (handles legacy/cached admin clients or editing an announcement to add a picture)
-- Date: 2026-12-19
-- ============================================================================

DROP TRIGGER IF EXISTS trg_push_announcements_global_image_update ON public.announcements_global;
CREATE TRIGGER trg_push_announcements_global_image_update
  AFTER UPDATE OF attachment_url, payload ON public.announcements_global
  FOR EACH ROW
  WHEN (
    public.fn_extract_first_image_url(OLD.attachment_url, NULL, OLD.payload, NULL) IS NULL
    AND public.fn_extract_first_image_url(NEW.attachment_url, NULL, NEW.payload, NULL) IS NOT NULL
  )
  EXECUTE FUNCTION public.fn_dispatch_push_notification();

DROP TRIGGER IF EXISTS trg_push_announcements_class_image_update ON public.announcements_class;
CREATE TRIGGER trg_push_announcements_class_image_update
  AFTER UPDATE OF attachment_url, payload ON public.announcements_class
  FOR EACH ROW
  WHEN (
    public.fn_extract_first_image_url(OLD.attachment_url, NULL, OLD.payload, NULL) IS NULL
    AND public.fn_extract_first_image_url(NEW.attachment_url, NULL, NEW.payload, NULL) IS NOT NULL
  )
  EXECUTE FUNCTION public.fn_dispatch_push_notification();
