-- =============================================================================
-- Migration 0034: AI API Keys Daily Quota Tracking & Refill Cooldown
-- =============================================================================
-- Tracks per-key daily usage (resetting at Midnight America/Los_Angeles Pacific
-- Time to match Google Gemini Free Tier RPD reset), configurable daily_limit,
-- and active HTTP 429 / 5xx cooldown_until timestamps for live refill countdowns
-- in the Super Admin Control Panel.

ALTER TABLE public.app_ai_api_keys
  ADD COLUMN IF NOT EXISTS daily_usage_count integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS daily_limit integer NOT NULL DEFAULT 1000,
  ADD COLUMN IF NOT EXISTS usage_pt_date date NOT NULL DEFAULT ((now() AT TIME ZONE 'America/Los_Angeles')::date),
  ADD COLUMN IF NOT EXISTS cooldown_until timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'app_ai_api_keys_daily_limit_check'
  ) THEN
    ALTER TABLE public.app_ai_api_keys
      ADD CONSTRAINT app_ai_api_keys_daily_limit_check CHECK (daily_limit >= 1);
  END IF;
END $$;

-- Update atomic Super Admin save RPC to preserve daily quota stats and persist
-- configurable `daily_limit` per key.
CREATE OR REPLACE FUNCTION public.admin_save_ai_api_keys(
  p_keys jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_item jsonb;
  v_idx integer := 0;
  v_id uuid;
  v_label text;
  v_key text;
  v_active boolean;
  v_daily_limit integer;
  v_keep_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;

  IF p_keys IS NULL OR jsonb_typeof(p_keys) <> 'array' THEN
    RAISE EXCEPTION 'p_keys must be a JSON array';
  END IF;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_keys)
  LOOP
    v_idx := v_idx + 1;
    v_label := COALESCE(NULLIF(trim(COALESCE(v_item->>'label', '')), ''), 'Key #' || v_idx);
    v_key := trim(COALESCE(v_item->>'api_key', ''));
    v_active := COALESCE((v_item->>'is_active')::boolean, true);
    v_daily_limit := GREATEST(1, COALESCE((v_item->>'daily_limit')::integer, 1000));

    IF char_length(v_key) < 10 THEN
      RAISE EXCEPTION 'API key at position % is too short', v_idx;
    END IF;

    v_id := NULL;
    IF COALESCE(trim(v_item->>'id'), '') ~ '^[0-9a-fA-F-]{36}$' THEN
      v_id := (v_item->>'id')::uuid;
    END IF;

    IF v_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.app_ai_api_keys WHERE id = v_id) THEN
      UPDATE public.app_ai_api_keys
      SET label = v_label,
          api_key = v_key,
          priority_order = v_idx,
          is_active = v_active,
          daily_limit = v_daily_limit,
          updated_at = now()
      WHERE id = v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    ELSE
      INSERT INTO public.app_ai_api_keys (
        label, api_key, priority_order, is_active, daily_limit
      ) VALUES (
        v_label, v_key, v_idx, v_active, v_daily_limit
      )
      RETURNING id INTO v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    END IF;
  END LOOP;

  IF array_length(v_keep_ids, 1) IS NULL THEN
    DELETE FROM public.app_ai_api_keys;
  ELSE
    DELETE FROM public.app_ai_api_keys
    WHERE NOT (id = ANY(v_keep_ids));
  END IF;

  RETURN (
    SELECT COALESCE(jsonb_agg(row_to_json(t) ORDER BY t.priority_order ASC), '[]'::jsonb)
    FROM public.app_ai_api_keys t
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_save_ai_api_keys(jsonb) TO authenticated;

-- Service-role RPC called by Edge Functions on a successful Gemini response.
-- Automatically resets `daily_usage_count` when Midnight Pacific Time rolls over.
CREATE OR REPLACE FUNCTION public.record_ai_key_usage(
  p_key_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_pt date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
BEGIN
  UPDATE public.app_ai_api_keys
  SET usage_count = usage_count + 1,
      daily_usage_count = CASE
        WHEN usage_pt_date = v_today_pt THEN daily_usage_count + 1
        ELSE 1
      END,
      usage_pt_date = v_today_pt,
      last_used_at = now(),
      last_error = NULL,
      cooldown_until = NULL,
      updated_at = now()
  WHERE id = p_key_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_ai_key_usage(uuid) TO service_role;

-- Compatibility alias for Edge Functions calling `increment_ai_key_usage`.
CREATE OR REPLACE FUNCTION public.increment_ai_key_usage(
  p_key_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.record_ai_key_usage(p_key_id);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.increment_ai_key_usage(uuid) TO service_role;

-- Service-role RPC called by Edge Functions on HTTP 429 / 401 / 403 / 5xx errors.
-- Sets `cooldown_until` to either next Midnight PT (if daily quota exhausted) or
-- ~65 seconds (for per-minute RPM 429) so the Super Admin Panel shows an exact
-- live refill countdown and the failover pool skips cooling keys automatically.
CREATE OR REPLACE FUNCTION public.record_ai_key_error(
  p_key_id uuid,
  p_error text,
  p_http_status integer DEFAULT 0
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_pt date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
  v_next_pt_midnight timestamptz := (
    (date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') + interval '1 day')
    AT TIME ZONE 'America/Los_Angeles'
  );
  v_err_lower text := lower(COALESCE(p_error, ''));
  v_is_daily_exhausted boolean := false;
  v_cooldown timestamptz := NULL;
BEGIN
  IF p_http_status = 429 THEN
    IF v_err_lower LIKE '%per day%'
       OR v_err_lower LIKE '%daily%'
       OR v_err_lower LIKE '%requestsperday%'
       OR v_err_lower LIKE '%rpd%' THEN
      v_is_daily_exhausted := true;
      v_cooldown := v_next_pt_midnight;
    ELSE
      v_cooldown := now() + interval '65 seconds';
    END IF;
  ELSIF p_http_status >= 500 THEN
    v_cooldown := now() + interval '30 seconds';
  END IF;

  UPDATE public.app_ai_api_keys
  SET last_error = left(COALESCE(NULLIF(trim(p_error), ''), 'HTTP ' || p_http_status), 220),
      cooldown_until = v_cooldown,
      daily_usage_count = CASE
        WHEN v_is_daily_exhausted THEN GREATEST(
          CASE WHEN usage_pt_date = v_today_pt THEN daily_usage_count ELSE 0 END,
          daily_limit
        )
        WHEN usage_pt_date = v_today_pt THEN daily_usage_count
        ELSE 0
      END,
      usage_pt_date = v_today_pt,
      updated_at = now()
  WHERE id = p_key_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_ai_key_error(uuid, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_ai_key_error(uuid, text, integer) TO service_role;
