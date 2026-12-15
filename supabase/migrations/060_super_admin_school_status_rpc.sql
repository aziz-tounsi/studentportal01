-- ============================================================================
-- MIGRATION 060: SUPER ADMIN SCHOOL STATUS & SUBSCRIPTION RPC
-- ============================================================================
-- Description:
--   1. Adds an authoritative, atomic SECURITY DEFINER RPC
--      public.super_admin_set_school_status(p_school_id, p_subscription_status)
--      so the PythaOne SaaS Console can suspend / reactivate a school across
--      schools, school_subscriptions, and ai_school_quotas in one transaction.
--   2. Strictly enforces public.is_super_admin() / role = 'super_admin'
--      server-side and returns structured JSONB diagnostics rather than a raw
--      HTTP 400 or forced-logout 403 when authorization fails.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.super_admin_set_school_status(
    p_school_id UUID,
    p_subscription_status TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID;
    v_caller_role TEXT;
    v_school RECORD;
    v_is_active BOOLEAN;
    v_default_plan_id UUID;
BEGIN
    v_uid := auth.uid();

    -- 1. Strict authorization check (never bypass super_admin verification)
    IF auth.role() <> 'service_role' THEN
        IF v_uid IS NULL THEN
            RETURN jsonb_build_object(
                'success', false,
                'error', 'Non authentifié : veuillez vous reconnecter avec un compte Super Admin.'
            );
        END IF;

        v_caller_role := public.get_user_role();
        IF COALESCE(v_caller_role, '') <> 'super_admin' AND NOT public.is_super_admin() THEN
            RETURN jsonb_build_object(
                'success', false,
                'error', format(
                    'Accès refusé : seul un Super Admin peut modifier le statut d''un établissement (rôle actuel : %s).',
                    COALESCE(v_caller_role, 'aucun profil')
                )
            );
        END IF;
    END IF;

    -- 2. Validate requested subscription status
    IF p_subscription_status IS NULL OR p_subscription_status NOT IN (
        'trial', 'active', 'past_due', 'suspended', 'cancelled'
    ) THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', format('Statut d''abonnement invalide : %s', COALESCE(p_subscription_status, 'NULL'))
        );
    END IF;

    -- 3. Verify target school exists
    SELECT id, name, is_active
    INTO v_school
    FROM public.schools
    WHERE id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Établissement introuvable.'
        );
    END IF;

    v_is_active := p_subscription_status NOT IN ('suspended', 'cancelled');

    -- 4. Update public.schools
    UPDATE public.schools
    SET is_active = v_is_active,
        updated_at = NOW()
    WHERE id = p_school_id;

    -- 5. Update or initialize public.school_subscriptions
    UPDATE public.school_subscriptions
    SET status = p_subscription_status::public.subscription_status,
        updated_at = NOW()
    WHERE school_id = p_school_id;

    IF NOT FOUND THEN
        SELECT id INTO v_default_plan_id
        FROM public.subscription_plans
        WHERE code = 'standard'
        LIMIT 1;

        IF v_default_plan_id IS NULL THEN
            SELECT id INTO v_default_plan_id
            FROM public.subscription_plans
            ORDER BY price_tnd_monthly ASC
            LIMIT 1;
        END IF;

        IF v_default_plan_id IS NOT NULL THEN
            INSERT INTO public.school_subscriptions (
                school_id,
                plan_id,
                status,
                billing_cycle,
                current_period_start,
                current_period_end,
                updated_at
            ) VALUES (
                p_school_id,
                v_default_plan_id,
                p_subscription_status::public.subscription_status,
                'monthly',
                NOW(),
                NOW() + INTERVAL '30 days',
                NOW()
            );
        END IF;
    END IF;

    -- 6. Update or initialize public.ai_school_quotas kill-switch
    UPDATE public.ai_school_quotas
    SET kill_switch_enabled = NOT v_is_active,
        updated_at = NOW()
    WHERE school_id = p_school_id;

    IF NOT FOUND THEN
        INSERT INTO public.ai_school_quotas (
            school_id,
            kill_switch_enabled,
            updated_at
        ) VALUES (
            p_school_id,
            NOT v_is_active,
            NOW()
        )
        ON CONFLICT (school_id) DO UPDATE
        SET kill_switch_enabled = EXCLUDED.kill_switch_enabled,
            updated_at = NOW();
    END IF;

    -- 7. Record audit trail
    INSERT INTO public.audit_logs (
        school_id,
        actor_id,
        actor_role,
        action,
        target_table,
        target_id,
        old_data,
        new_data
    ) VALUES (
        p_school_id,
        v_uid,
        COALESCE(v_caller_role, 'super_admin'),
        CASE WHEN v_is_active THEN 'reactivate_school' ELSE 'suspend_school' END,
        'schools',
        p_school_id,
        jsonb_build_object('is_active', v_school.is_active),
        jsonb_build_object('is_active', v_is_active, 'subscription_status', p_subscription_status)
    );

    RETURN jsonb_build_object(
        'success', true,
        'school_id', p_school_id,
        'is_active', v_is_active,
        'subscription_status', p_subscription_status
    );
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object(
        'success', false,
        'error', SQLERRM
    );
END;
$$;

REVOKE ALL ON FUNCTION public.super_admin_set_school_status(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.super_admin_set_school_status(UUID, TEXT) TO authenticated;
