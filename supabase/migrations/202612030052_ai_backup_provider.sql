-- Backup AI provider for text questions (PLAN #23). Kept apart from
-- app_ai_api_keys because older Edge Functions send every key in that table
-- to Google. The key can be written but never read back by a client.

CREATE TABLE IF NOT EXISTS public.app_ai_backup_provider (
  provider text PRIMARY KEY CHECK (provider IN ('GROQ')),
  api_key text NOT NULL CHECK (char_length(api_key) >= 20),
  is_active boolean NOT NULL DEFAULT true,
  use_first boolean NOT NULL DEFAULT false,
  last_used_at timestamptz,
  last_error text,
  last_error_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.app_ai_backup_provider ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_ai_backup_provider FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_get_ai_backup()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.app_ai_backup_provider;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;
  SELECT * INTO v_row FROM public.app_ai_backup_provider WHERE provider = 'GROQ';
  RETURN jsonb_build_object(
    'configured', v_row.provider IS NOT NULL,
    'key_tail', right(v_row.api_key, 4),
    'is_active', COALESCE(v_row.is_active, false),
    'use_first', COALESCE(v_row.use_first, false),
    'last_used_at', v_row.last_used_at,
    'last_error', v_row.last_error,
    'last_error_at', v_row.last_error_at,
    'week', (
      SELECT jsonb_build_object(
        'failed', count(*) FILTER (WHERE NOT ok),
        'gemini_answers', count(*) FILTER (WHERE ok AND model LIKE 'gemini%'),
        'gemini_first_ms', round(avg(first_token_ms) FILTER (WHERE ok AND model LIKE 'gemini%')),
        'groq_answers', count(*) FILTER (WHERE ok AND model NOT LIKE 'gemini%'),
        'groq_first_ms', round(avg(first_token_ms) FILTER (WHERE ok AND model NOT LIKE 'gemini%'))
      )
      FROM public.ai_assistant_events
      WHERE created_at > now() - interval '7 days'
    )
  );
END;
$$;

-- A NULL or empty key keeps the saved one. The key itself is never returned.
CREATE OR REPLACE FUNCTION public.admin_save_ai_backup(
  p_api_key text, p_is_active boolean, p_use_first boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_key text := NULLIF(btrim(COALESCE(p_api_key, '')), '');
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;
  IF v_key IS NOT NULL THEN
    IF v_key !~ '^gsk_[A-Za-z0-9_-]{16,}$' THEN
      RAISE EXCEPTION 'INVALID_GROQ_KEY: a Groq key starts with gsk_';
    END IF;
    INSERT INTO public.app_ai_backup_provider (provider, api_key, is_active, use_first)
    VALUES ('GROQ', v_key, COALESCE(p_is_active, true), COALESCE(p_use_first, false))
    ON CONFLICT (provider) DO UPDATE
      SET api_key = EXCLUDED.api_key, is_active = EXCLUDED.is_active,
          use_first = EXCLUDED.use_first, last_error = NULL, last_error_at = NULL,
          updated_at = now();
  ELSE
    UPDATE public.app_ai_backup_provider
    SET is_active = COALESCE(p_is_active, is_active),
        use_first = COALESCE(p_use_first, use_first),
        updated_at = now()
    WHERE provider = 'GROQ';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'KEY_REQUIRED: add a key first';
    END IF;
  END IF;
  RETURN public.admin_get_ai_backup();
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_delete_ai_backup()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;
  DELETE FROM public.app_ai_backup_provider WHERE provider = 'GROQ';
END;
$$;

REVOKE ALL ON FUNCTION public.admin_get_ai_backup() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_save_ai_backup(text, boolean, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_delete_ai_backup() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_ai_backup() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_ai_backup(text, boolean, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_ai_backup() TO authenticated;
