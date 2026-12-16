-- ==============================================================================
-- Migration 064: Fix absence_records & grades Statement Timeout (57014) in Admin
-- ==============================================================================
-- Root cause: Admin Dashboard queries school-wide absence_records ordered by date.
-- Unwrapped PL/pgSQL calls in RLS policies (is_current_user_access_active,
-- get_user_school_id, get_user_role, is_super_admin) plus an IN (SELECT ...)
-- subplan executed per row across thousands of rows, hitting PostgreSQL's 8s
-- statement_timeout (SQLSTATE 57014), causing Admin Dashboard to show 0 absences.
--
-- Fix:
--   1. Backfill missing school_id / student_id on absence_records & grades and
--      auto-populate them via BEFORE INSERT/UPDATE triggers from enrollments.
--   2. Add composite (school_id, date DESC, created_at DESC) indexes.
--   3. Wrap all RLS helper calls in scalar `(SELECT ...)` InitPlans so Postgres
--      evaluates them ONCE per query instead of once per row.
-- ==============================================================================

-- 1. Backfill missing school_id and student_id from enrollments
UPDATE public.absence_records a
SET
  school_id = COALESCE(a.school_id, e.school_id),
  student_id = COALESCE(a.student_id, e.user_id)
FROM public.enrollments e
WHERE a.enrollment_id = e.id
  AND (a.school_id IS NULL OR a.student_id IS NULL);

UPDATE public.grades g
SET
  school_id = COALESCE(g.school_id, e.school_id),
  student_id = COALESCE(g.student_id, e.user_id)
FROM public.enrollments e
WHERE g.enrollment_id = e.id
  AND (g.school_id IS NULL OR g.student_id IS NULL);

-- 2. Auto-populate school_id & student_id on insert/update from enrollment_id
CREATE OR REPLACE FUNCTION public.populate_enrollment_tenant_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_enr RECORD;
BEGIN
  IF (NEW.school_id IS NULL OR NEW.student_id IS NULL) AND NEW.enrollment_id IS NOT NULL THEN
    SELECT school_id, user_id
    INTO v_enr
    FROM public.enrollments
    WHERE id = NEW.enrollment_id;

    IF FOUND THEN
      NEW.school_id := COALESCE(NEW.school_id, v_enr.school_id);
      NEW.student_id := COALESCE(NEW.student_id, v_enr.user_id);
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_populate_absence_record_tenant ON public.absence_records;
CREATE TRIGGER trg_populate_absence_record_tenant
  BEFORE INSERT OR UPDATE ON public.absence_records
  FOR EACH ROW
  EXECUTE FUNCTION public.populate_enrollment_tenant_fields();

DROP TRIGGER IF EXISTS trg_populate_grade_tenant ON public.grades;
CREATE TRIGGER trg_populate_grade_tenant
  BEFORE INSERT OR UPDATE ON public.grades
  FOR EACH ROW
  EXECUTE FUNCTION public.populate_enrollment_tenant_fields();

-- 3. Composite indexes for fast school-wide Admin Dashboard queries
CREATE INDEX IF NOT EXISTS idx_absence_records_school_date
  ON public.absence_records(school_id, date DESC, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_absence_records_enrollment_id
  ON public.absence_records(enrollment_id);

CREATE INDEX IF NOT EXISTS idx_absence_records_student_id
  ON public.absence_records(student_id);

CREATE INDEX IF NOT EXISTS idx_grades_school_enrollment
  ON public.grades(school_id, enrollment_id);

-- 4. InitPlan-cached RLS policies on absence_records & grades
DROP POLICY IF EXISTS "absences_active_access_restrictive" ON public.absence_records;
CREATE POLICY "absences_active_access_restrictive" ON public.absence_records
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT public.is_current_user_access_active()));

DROP POLICY IF EXISTS "absences_select_tenant" ON public.absence_records;
CREATE POLICY "absences_select_tenant" ON public.absence_records
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
        OR student_id = (SELECT auth.uid())
        OR enrollment_id IN (
          SELECT e.id FROM public.enrollments e WHERE e.user_id = (SELECT auth.uid())
        )
      )
    )
  );

DROP POLICY IF EXISTS "absences_manage_tenant" ON public.absence_records;
CREATE POLICY "absences_manage_tenant" ON public.absence_records
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.is_school_admin())
        OR (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
      )
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.is_school_admin())
        OR (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
      )
    )
  );

DROP POLICY IF EXISTS "grades_active_access_restrictive" ON public.grades;
CREATE POLICY "grades_active_access_restrictive" ON public.grades
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT public.is_current_user_access_active()));

DROP POLICY IF EXISTS "grades_select_tenant" ON public.grades;
CREATE POLICY "grades_select_tenant" ON public.grades
  FOR SELECT TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
        OR student_id = (SELECT auth.uid())
        OR enrollment_id IN (
          SELECT e.id FROM public.enrollments e WHERE e.user_id = (SELECT auth.uid())
        )
      )
    )
  );

DROP POLICY IF EXISTS "grades_manage_tenant" ON public.grades;
CREATE POLICY "grades_manage_tenant" ON public.grades
  FOR ALL TO authenticated
  USING (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.is_school_admin())
        OR (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
      )
    )
  )
  WITH CHECK (
    (SELECT public.is_super_admin())
    OR (
      school_id = (SELECT public.get_user_school_id())
      AND (
        (SELECT public.is_school_admin())
        OR (SELECT public.get_user_role()) IN ('teacher', 'staff', 'admin', 'owner', 'manager')
      )
    )
  );
