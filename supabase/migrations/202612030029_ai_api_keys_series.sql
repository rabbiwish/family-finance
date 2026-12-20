-- =============================================================================
-- Migration 0029: Super Admin AI API Key Series (Auto-Failover Pool)
-- =============================================================================
-- Stores an ordered list of Gemini API keys manageable exclusively by
-- `SUPER_ADMIN` users from the Super Admin Control Panel. The `ai-parse-entry`
-- Edge Function reads active keys in `priority_order ASC` using the service
-- role and automatically fails over to the next key on HTTP 429 / quota errors.

CREATE TABLE IF NOT EXISTS public.app_ai_api_keys (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  label          text NOT NULL CHECK (char_length(trim(label)) BETWEEN 1 AND 80),
  api_key        text NOT NULL CHECK (char_length(trim(api_key)) >= 10),
  priority_order integer NOT NULL DEFAULT 1,
  is_active      boolean NOT NULL DEFAULT true,
  usage_count    bigint NOT NULL DEFAULT 0,
  last_used_at   timestamptz,
  last_error     text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_app_ai_api_keys_order
  ON public.app_ai_api_keys (is_active, priority_order ASC);

ALTER TABLE public.app_ai_api_keys ENABLE ROW LEVEL SECURITY;

-- Strict Super Admin only RLS: normal authenticated users can NEVER read keys.
DROP POLICY IF EXISTS app_ai_api_keys_admin_all ON public.app_ai_api_keys;
CREATE POLICY app_ai_api_keys_admin_all ON public.app_ai_api_keys
  FOR ALL
  TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- Atomic RPC for Super Admin to replace/save the ordered AI API key series.
-- Preserves `usage_count` and `last_used_at` for keys whose `id` is retained.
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
          updated_at = now()
      WHERE id = v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    ELSE
      INSERT INTO public.app_ai_api_keys (
        label, api_key, priority_order, is_active
      ) VALUES (
        v_label, v_key, v_idx, v_active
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
