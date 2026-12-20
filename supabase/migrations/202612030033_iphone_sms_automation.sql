-- iPhone Apple Shortcuts SMS Auto-Capture & Gemini AI Automation
-- Per-member revocable webhook tokens + cloud pending SMS review queue.

CREATE TABLE IF NOT EXISTS public.sms_webhook_tokens (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id  uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  member_id  uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  token      text NOT NULL UNIQUE,
  auto_post  boolean NOT NULL DEFAULT false,
  is_active  boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (family_id, member_id)
);

CREATE TABLE IF NOT EXISTS public.pending_sms_entries (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id        uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  member_id        uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  sender           text NOT NULL DEFAULT '',
  raw_message      text NOT NULL,
  tx_kind          text NOT NULL DEFAULT 'EXPENSE' CHECK (tx_kind IN ('EXPENSE', 'INCOME', 'TRANSFER')),
  amount_paisa     bigint NOT NULL DEFAULT 0 CHECK (amount_paisa >= 0),
  fee_paisa        bigint NOT NULL DEFAULT 0 CHECK (fee_paisa >= 0),
  from_account_id  uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  to_account_id    uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  description      text NOT NULL DEFAULT '',
  entry_date       date NOT NULL DEFAULT CURRENT_DATE,
  status           text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'APPROVED', 'AUTO_POSTED', 'DISMISSED')),
  journal_entry_id uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_pending_sms_family_status
  ON public.pending_sms_entries(family_id, status, created_at DESC);

ALTER TABLE public.sms_webhook_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pending_sms_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sms_webhook_tokens_family_select ON public.sms_webhook_tokens;
CREATE POLICY sms_webhook_tokens_family_select ON public.sms_webhook_tokens
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS pending_sms_entries_family_all ON public.pending_sms_entries;
CREATE POLICY pending_sms_entries_family_all ON public.pending_sms_entries
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime safely for instant Home Banner updates
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'pending_sms_entries'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.pending_sms_entries;
  END IF;
END $$;

-- Get or create (or regenerate) personal webhook token for calling member
CREATE OR REPLACE FUNCTION public.get_or_create_sms_webhook_token(
  p_family_id  uuid,
  p_regenerate boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_row    public.sms_webhook_tokens;
  v_token  text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  SELECT * INTO v_row
  FROM public.sms_webhook_tokens
  WHERE family_id = p_family_id AND member_id = v_caller.id;

  IF v_row.id IS NULL OR p_regenerate THEN
    v_token := 'ff_sms_' || encode(gen_random_bytes(18), 'hex');
    INSERT INTO public.sms_webhook_tokens (family_id, member_id, token, is_active, updated_at)
    VALUES (p_family_id, v_caller.id, v_token, true, now())
    ON CONFLICT (family_id, member_id) DO UPDATE SET
      token = EXCLUDED.token,
      is_active = true,
      updated_at = now()
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'token', v_row.token,
    'auto_post', v_row.auto_post,
    'is_active', v_row.is_active
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_sms_webhook_auto_post(
  p_family_id uuid,
  p_auto_post boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  UPDATE public.sms_webhook_tokens
  SET auto_post = COALESCE(p_auto_post, false),
      updated_at = now()
  WHERE family_id = p_family_id AND member_id = v_caller.id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_or_create_sms_webhook_token(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_sms_webhook_auto_post(uuid, boolean) TO authenticated;
