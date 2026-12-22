-- Security hardening after the 1.1–1.4 review (PLAN #6).

-- 1) revalue_precious_metal had no sign-in / membership check: anyone who knew
--    an item's account id could change its rate. Same rule as save_precious_metal
--    and revalue_asset now: active family head only.
CREATE OR REPLACE FUNCTION public.revalue_precious_metal(
  p_account_id               uuid,
  p_new_rate_per_vori_paisa  bigint,
  p_entry_date               date DEFAULT CURRENT_DATE,
  p_client_tx_id             uuid DEFAULT NULL,
  p_description              text DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_pm          public.precious_metals;
  v_caller      public.family_members;
  v_new_value   bigint;
  v_cur_value   bigint;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_pm FROM public.precious_metals WHERE account_id = p_account_id;
  IF v_pm.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Precious metal item not found';
  END IF;

  v_caller := public.current_active_member(v_pm.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage precious metals';
  END IF;

  v_new_value := ROUND(v_pm.weight_vori * GREATEST(COALESCE(p_new_rate_per_vori_paisa, 0), 0))::bigint;

  UPDATE public.precious_metals
  SET current_rate_per_vori_paisa = GREATEST(COALESCE(p_new_rate_per_vori_paisa, 0), 0),
      updated_at = now()
  WHERE id = v_pm.id;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_cur_value
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id AND je.status = 'POSTED';

  IF v_new_value <> v_cur_value THEN
    PERFORM public.revalue_asset(
      p_account_id => p_account_id,
      p_client_tx_id => COALESCE(p_client_tx_id, gen_random_uuid()),
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_new_value_paisa => v_new_value,
      p_description => COALESCE(NULLIF(btrim(p_description), ''), 'Market rate update')
    );
  END IF;
END;
$$;

-- 2) Internal helper: only other SECURITY DEFINER functions may call it.
REVOKE ALL ON FUNCTION public._get_or_create_deferred_emi_account(uuid) FROM PUBLIC, anon, authenticated;

-- 3) Stale overload from migration 037 (client_tx_id uuid). The app calls the
--    039 version (client_tx_id text); two overloads with the same argument names
--    make PostgREST's choice ambiguous.
DROP FUNCTION IF EXISTS public.post_credit_card_emi_installment(uuid, uuid, date, bigint, bigint, uuid, uuid, text);

-- 4) No SECURITY DEFINER function in public needs signed-out callers except the
--    ones below (app start-up gate, admin check, RLS helper, platform event
--    trigger). Revoke EXECUTE from PUBLIC/anon for every other one; signed-in
--    users keep access, and each function still checks membership itself.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef
      AND p.proname NOT IN ('get_app_control_state', 'is_app_admin', 'current_active_member', 'rls_auto_enable')
      AND has_function_privilege('anon', p.oid, 'EXECUTE')
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', r.sig);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.sig);
  END LOOP;
END;
$$;

-- Trigger function: fires as a trigger, never called through the API.
REVOKE EXECUTE ON FUNCTION public.verify_journal_entry_balanced() FROM authenticated;

-- Internal helpers stay closed to signed-in API callers too.
REVOKE ALL ON FUNCTION public._get_or_create_deferred_emi_account(uuid) FROM authenticated;

-- AI key bookkeeping is done only by Edge Functions with the service role.
REVOKE ALL ON FUNCTION public.increment_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_ai_key_error(uuid, text, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.increment_ai_key_usage(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_ai_key_error(uuid, text, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_ai_key_usage(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public._get_or_create_deferred_emi_account(uuid) TO service_role;
