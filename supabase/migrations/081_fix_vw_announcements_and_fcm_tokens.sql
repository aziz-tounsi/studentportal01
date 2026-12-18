-- ==============================================================================
-- Migration 081: Fix vw_announcements class/student school_id & FCM token index
-- ==============================================================================
-- Root causes fixed:
--   1. public.vw_announcements returned `NULL::uuid AS school_id` for every row
--      from `announcements_class`, causing Admin Dashboard `.eq('school_id', ...)`
--      queries to hide all class & student announcements and return 0 rows.
--   2. Ensure all `announcements_class` rows inherit `school_id` from `classes`
--      if ever NULL, and restore accurate `scope` ('student' vs 'class').
--   3. Keep `vw_announcements` running with `security_invoker = true` so strict
--      multi-tenant RLS on `announcements_global`, `announcements_class`, and
--      `classes` remains enforced.
-- ==============================================================================

-- 1. Backfill any announcements_class rows missing school_id from their class
UPDATE public.announcements_class c
SET school_id = cl.school_id
FROM public.classes cl
WHERE c.class_id = cl.id
  AND c.school_id IS NULL
  AND cl.school_id IS NOT NULL;

-- 2. Recreate vw_announcements with proper school_id and student/class scope
CREATE OR REPLACE VIEW public.vw_announcements
WITH (security_invoker = true) AS
SELECT
  g.id,
  'global'::text AS scope,
  g.school_id,
  NULL::uuid AS class_id,
  NULL::uuid AS group_id,
  g.title,
  g.body,
  COALESCE(g.is_important, false) AS is_important,
  COALESCE(g.is_pinned, false) AS is_pinned,
  COALESCE(g.announcement_type, 'general'::text) AS announcement_type,
  COALESCE(g.sender_type, 'administration'::text) AS sender_type,
  g.sender_label,
  g.sender_avatar_text,
  g.published_at,
  g.attachment_url,
  g.attachment_name,
  g.created_by,
  g.created_at,
  COALESCE(g.has_attachment, false) AS has_attachment,
  NULL::text AS class_name,
  g.deleted_at,
  COALESCE(g.payload, '{}'::jsonb) AS payload
FROM public.announcements_global g
WHERE g.deleted_at IS NULL

UNION ALL

SELECT
  c.id,
  CASE
    WHEN NULLIF(trim(COALESCE(c.payload ->> 'target_student_id', '')), '') IS NOT NULL
      OR COALESCE(c.payload ->> 'scope', '') = 'student'
      OR COALESCE(c.body, '') LIKE '**@%'
    THEN 'student'::text
    ELSE 'class'::text
  END AS scope,
  COALESCE(c.school_id, cl.school_id) AS school_id,
  c.class_id,
  c.group_id,
  c.title,
  c.body,
  COALESCE(c.is_important, false) AS is_important,
  COALESCE(c.is_pinned, false) AS is_pinned,
  COALESCE(c.announcement_type, 'general'::text) AS announcement_type,
  COALESCE(c.sender_type, 'administration'::text) AS sender_type,
  c.sender_label,
  c.sender_avatar_text,
  c.published_at,
  c.attachment_url,
  c.attachment_name,
  c.created_by,
  c.created_at,
  COALESCE(c.has_attachment, false) AS has_attachment,
  cl.name AS class_name,
  c.deleted_at,
  COALESCE(c.payload, '{}'::jsonb) AS payload
FROM public.announcements_class c
LEFT JOIN public.classes cl ON c.class_id = cl.id
WHERE c.deleted_at IS NULL;

GRANT SELECT ON public.vw_announcements TO authenticated;

-- 3. Helpful index on user_fcm_tokens(user_id) for push fanout lookups
CREATE INDEX IF NOT EXISTS idx_user_fcm_tokens_user_id
  ON public.user_fcm_tokens(user_id);
