-- Dream Goals (Family Savings Goals) with optional live account linking
-- and per-member contribution history.

CREATE TABLE IF NOT EXISTS public.dream_goals (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id            uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  title                text NOT NULL,
  emoji                text NOT NULL DEFAULT '🌟',
  color_hex            text NOT NULL DEFAULT '#0B6E5F',
  target_paisa         bigint NOT NULL CHECK (target_paisa > 0),
  saved_paisa          bigint NOT NULL DEFAULT 0 CHECK (saved_paisa >= 0),
  target_date          date,
  linked_account_id    uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  note                 text NOT NULL DEFAULT '',
  is_archived          boolean NOT NULL DEFAULT false,
  created_by_member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dream_goals_family ON public.dream_goals(family_id);

CREATE TABLE IF NOT EXISTS public.dream_goal_contributions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id        uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  goal_id          uuid NOT NULL REFERENCES public.dream_goals(id) ON DELETE CASCADE,
  member_id        uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  amount_paisa     bigint NOT NULL CHECK (amount_paisa > 0),
  contributed_on   date NOT NULL DEFAULT CURRENT_DATE,
  note             text NOT NULL DEFAULT '',
  journal_entry_id uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dream_goal_contributions_goal ON public.dream_goal_contributions(goal_id);

ALTER TABLE public.dream_goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dream_goal_contributions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS dream_goals_family_all ON public.dream_goals;
CREATE POLICY dream_goals_family_all ON public.dream_goals
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS dream_goal_contributions_family_all ON public.dream_goal_contributions;
CREATE POLICY dream_goal_contributions_family_all ON public.dream_goal_contributions
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime safely
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'dream_goals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dream_goals;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'dream_goal_contributions'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dream_goal_contributions;
  END IF;
END $$;

-- Atomic contribution RPC: logs contribution, increments saved_paisa,
-- and optionally transfers funds to linked_account_id via double-entry ledger.
CREATE OR REPLACE FUNCTION public.contribute_dream_goal(
  p_goal_id          uuid,
  p_amount_paisa     bigint,
  p_contributed_on   date DEFAULT CURRENT_DATE,
  p_note             text DEFAULT '',
  p_from_account_id  uuid DEFAULT NULL,
  p_client_tx_id     uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_goal          public.dream_goals;
  v_caller        public.family_members;
  v_entry_id      uuid;
  v_contrib_id    uuid;
  v_date          date := COALESCE(p_contributed_on, CURRENT_DATE);
  v_note          text := COALESCE(btrim(p_note), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Contribution amount must be > 0';
  END IF;

  SELECT * INTO v_goal FROM public.dream_goals WHERE id = p_goal_id FOR UPDATE;
  IF v_goal.id IS NULL THEN
    RAISE EXCEPTION 'GOAL_NOT_FOUND: Dream goal not found';
  END IF;

  v_caller := public.current_active_member(v_goal.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  -- If the goal is linked to a ledger account and a source account is chosen,
  -- post a balanced TRANSFER entry into the linked savings/bank account.
  IF p_from_account_id IS NOT NULL
     AND v_goal.linked_account_id IS NOT NULL
     AND p_from_account_id <> v_goal.linked_account_id THEN
    PERFORM public._assert_entry_date_unlocked(v_goal.family_id, v_date);
    INSERT INTO public.journal_entries (
      family_id, client_tx_id, entry_date, tx_kind, transfer_subtype,
      description, created_by_member_id, attributed_member_id
    ) VALUES (
      v_goal.family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_date,
      'TRANSFER',
      'SAVINGS_CONTRIBUTION',
      CASE WHEN v_note = '' THEN 'Dream Goal: ' || v_goal.title ELSE v_goal.title || ' — ' || v_note END,
      v_caller.id,
      v_caller.id
    ) RETURNING id INTO v_entry_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_goal.linked_account_id, p_amount_paisa, 0),
      (v_entry_id, p_from_account_id, 0, p_amount_paisa);
  END IF;

  UPDATE public.dream_goals
  SET saved_paisa = saved_paisa + p_amount_paisa,
      updated_at = now()
  WHERE id = v_goal.id;

  INSERT INTO public.dream_goal_contributions (
    family_id, goal_id, member_id, amount_paisa, contributed_on, note, journal_entry_id
  ) VALUES (
    v_goal.family_id, v_goal.id, v_caller.id, p_amount_paisa, v_date, v_note, v_entry_id
  ) RETURNING id INTO v_contrib_id;

  RETURN v_contrib_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.contribute_dream_goal(uuid, bigint, date, text, uuid, uuid) TO authenticated;
