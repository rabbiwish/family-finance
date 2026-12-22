-- Account deletion requests (PLAN #19, Google Play "delete account" rule).
-- The app records the request; nothing is erased automatically. The owner
-- reviews each request and deletes the account and its data by hand (a
-- family's ledger is shared, so a head with other members must hand over
-- first). Status: PENDING -> DONE / CANCELLED.

CREATE TABLE IF NOT EXISTS public.account_deletion_requests (
  user_id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
  email text,
  reason text,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'DONE', 'CANCELLED')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  handled_at timestamptz
);

ALTER TABLE public.account_deletion_requests ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS account_deletion_requests_own ON public.account_deletion_requests;
CREATE POLICY account_deletion_requests_own
  ON public.account_deletion_requests
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

REVOKE ALL ON public.account_deletion_requests FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.account_deletion_requests FROM authenticated;

CREATE OR REPLACE FUNCTION public.request_account_deletion(p_reason text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  INSERT INTO public.account_deletion_requests (user_id, email, reason, status, requested_at, handled_at)
  VALUES (
    v_uid,
    (SELECT email FROM auth.users WHERE id = v_uid),
    NULLIF(left(btrim(COALESCE(p_reason, '')), 500), ''),
    'PENDING',
    now(),
    NULL
  )
  ON CONFLICT (user_id) DO UPDATE
    SET reason = EXCLUDED.reason, status = 'PENDING', requested_at = now(), handled_at = NULL;
  -- Stop pushes to this person's phones right away.
  UPDATE public.device_push_tokens SET is_active = false WHERE user_id = v_uid;
  RETURN jsonb_build_object('status', 'PENDING', 'requested_at', now());
END;
$$;

REVOKE ALL ON FUNCTION public.request_account_deletion(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_account_deletion(text) TO authenticated;
