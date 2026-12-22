-- =============================================================================
-- Migration 0037: Credit Card EMI Plans, Conversion & Monthly Installment Billing
-- =============================================================================
-- Supports both:
--   1. Adding already-running mid-cycle EMIs (e.g., 7/24 or 4/6 from bank statements)
--   2. Converting a recent credit card purchase into a 0% or interest-bearing EMI
--      (removing the full lump-sum from the current bill and tracking blocked limit)
--   3. 1-tap monthly installment posting with optional separate EMI interest charge.

CREATE TABLE IF NOT EXISTS public.credit_card_emis (
  id                         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id                  uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  credit_card_id             uuid NOT NULL REFERENCES public.credit_cards(id) ON DELETE CASCADE,
  card_account_id            uuid NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
  expense_account_id         uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  interest_account_id        uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  title                      text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 120),
  principal_paisa            bigint NOT NULL CHECK (principal_paisa > 0),
  monthly_installment_paisa  bigint NOT NULL CHECK (monthly_installment_paisa > 0),
  default_interest_paisa     bigint NOT NULL DEFAULT 0 CHECK (default_interest_paisa >= 0),
  total_installments         integer NOT NULL CHECK (total_installments BETWEEN 2 AND 120),
  billed_installments        integer NOT NULL DEFAULT 0 CHECK (billed_installments >= 0 AND billed_installments <= total_installments),
  start_date                 date NOT NULL DEFAULT CURRENT_DATE,
  source_entry_id            uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  status                     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'COMPLETED', 'CANCELLED')),
  notes                      text NOT NULL DEFAULT '',
  created_at                 timestamptz NOT NULL DEFAULT now(),
  updated_at                 timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_credit_card_emis_family_card
  ON public.credit_card_emis (family_id, credit_card_id, status);

ALTER TABLE public.credit_card_emis ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS credit_card_emis_family_select ON public.credit_card_emis;
CREATE POLICY credit_card_emis_family_select ON public.credit_card_emis
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
    )
  );

DROP POLICY IF EXISTS credit_card_emis_head_write ON public.credit_card_emis;
CREATE POLICY credit_card_emis_head_write ON public.credit_card_emis
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
        AND fm.role = 'HEAD'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
        AND fm.role = 'HEAD'
    )
  );

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'credit_card_emis'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.credit_card_emis;
  END IF;
END $$;

-- Create an ongoing EMI OR convert an existing credit card purchase to EMI.
CREATE OR REPLACE FUNCTION public.create_credit_card_emi(
  p_family_id uuid,
  p_credit_card_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer DEFAULT 0,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_start_date date DEFAULT CURRENT_DATE,
  p_source_entry_id uuid DEFAULT NULL,
  p_reverse_from_bill boolean DEFAULT false,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_card        public.credit_cards;
  v_source      public.journal_entries;
  v_emi_id      uuid;
  v_rev_id      uuid;
  v_exp_acc_id  uuid := p_expense_account_id;
  v_status      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can manage credit card EMIs';
  END IF;

  SELECT * INTO v_card
  FROM public.credit_cards
  WHERE id = p_credit_card_id AND family_id = p_family_id;

  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CARD_NOT_FOUND: Credit card not found';
  END IF;

  IF p_principal_paisa IS NULL OR p_principal_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Principal must be positive';
  END IF;

  IF p_monthly_installment_paisa IS NULL OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Monthly installment must be positive';
  END IF;

  IF p_total_installments IS NULL OR p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INPUT: Total installments must be between 2 and 120';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_INPUT: Billed installments out of range';
  END IF;

  -- If converting an existing card purchase, void the original lump-sum charge
  -- (or post a balanced reversal on the card when no source entry is linked).
  IF COALESCE(p_reverse_from_bill, false) THEN
    IF p_source_entry_id IS NOT NULL THEN
      SELECT * INTO v_source
      FROM public.journal_entries
      WHERE id = p_source_entry_id AND family_id = p_family_id
      FOR UPDATE;

      IF v_source.id IS NOT NULL AND v_source.status = 'POSTED' THEN
        PERFORM public._assert_entry_date_unlocked(p_family_id, v_source.entry_date);

        -- Inherit original expense category if caller did not explicitly pass one
        IF v_exp_acc_id IS NULL THEN
          SELECT jl.account_id INTO v_exp_acc_id
          FROM public.journal_lines jl
          JOIN public.accounts a ON a.id = jl.account_id
          WHERE jl.journal_entry_id = v_source.id
            AND a.account_type = 'EXPENSE'
            AND jl.debit_paisa > 0
          LIMIT 1;
        END IF;

        UPDATE public.journal_entries
        SET status = 'VOIDED',
            voided_by_member_id = v_caller.id,
            voided_at = now()
        WHERE id = v_source.id;
      END IF;
    ELSE
      -- Reversal adjustment entry: Dr. Credit Card Liability / Cr. Expense Category
      IF v_exp_acc_id IS NULL THEN
        SELECT id INTO v_exp_acc_id
        FROM public.accounts
        WHERE family_id = p_family_id
          AND account_type = 'EXPENSE'
          AND is_archived = false
        ORDER BY sort_order ASC
        LIMIT 1;
      END IF;

      IF v_exp_acc_id IS NOT NULL THEN
        PERFORM public._assert_entry_date_unlocked(p_family_id, COALESCE(p_start_date, CURRENT_DATE));
        INSERT INTO public.journal_entries (
          family_id, client_tx_id, entry_date, tx_kind, description,
          created_by_member_id, attributed_member_id
        ) VALUES (
          p_family_id, gen_random_uuid(), COALESCE(p_start_date, CURRENT_DATE),
          'EXPENSE', 'EMI Conversion Reversal: ' || btrim(p_title),
          v_caller.id, v_caller.id
        )
        RETURNING id INTO v_rev_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
        VALUES
          (v_rev_id, v_card.account_id, p_principal_paisa, 0),
          (v_rev_id, v_exp_acc_id, 0, p_principal_paisa);
      END IF;
    END IF;
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id,
    expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date,
    source_entry_id, status, notes
  ) VALUES (
    p_family_id, p_credit_card_id, v_card.account_id,
    v_exp_acc_id, p_interest_account_id,
    btrim(p_title), p_principal_paisa, p_monthly_installment_paisa,
    GREATEST(0, COALESCE(p_default_interest_paisa, 0)),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_status, COALESCE(p_notes, '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_credit_card_emi(uuid, uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, date, uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_credit_card_emi(uuid, uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, date, uuid, boolean, text) TO authenticated;

-- Post one monthly EMI installment (+ optional separate EMI interest charge)
-- onto the credit card's current statement bill.
CREATE OR REPLACE FUNCTION public.post_credit_card_emi_installment(
  p_emi_id uuid,
  p_client_tx_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_installment_paisa bigint DEFAULT NULL,
  p_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_emi          public.credit_card_emis;
  v_caller       public.family_members;
  v_existing_id  uuid;
  v_entry_id     uuid;
  v_inst_paisa   bigint;
  v_int_paisa    bigint;
  v_exp_acc_id   uuid;
  v_int_acc_id   uuid;
  v_next_num     integer;
  v_desc         text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND: EMI plan not found';
  END IF;

  v_caller := public.current_active_member(v_emi.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can post EMI installments';
  END IF;

  -- Idempotency check
  IF p_client_tx_id IS NOT NULL THEN
    SELECT id INTO v_existing_id
    FROM public.journal_entries
    WHERE family_id = v_emi.family_id AND client_tx_id = p_client_tx_id
    LIMIT 1;
    IF v_existing_id IS NOT NULL THEN
      RETURN v_existing_id;
    END IF;
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED: All installments for this EMI are already billed';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_emi.family_id, COALESCE(p_entry_date, CURRENT_DATE));

  v_inst_paisa := COALESCE(p_installment_paisa, v_emi.monthly_installment_paisa);
  v_int_paisa := GREATEST(0, COALESCE(p_interest_paisa, 0));

  IF v_inst_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Installment amount must be positive';
  END IF;

  v_exp_acc_id := COALESCE(p_expense_account_id, v_emi.expense_account_id);
  IF v_exp_acc_id IS NULL THEN
    SELECT id INTO v_exp_acc_id
    FROM public.accounts
    WHERE family_id = v_emi.family_id
      AND account_type = 'EXPENSE'
      AND is_archived = false
    ORDER BY sort_order ASC
    LIMIT 1;
  END IF;

  IF v_int_paisa > 0 THEN
    v_int_acc_id := COALESCE(p_interest_account_id, v_emi.interest_account_id);
    IF v_int_acc_id IS NULL THEN
      SELECT id INTO v_int_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id
        AND account_type = 'EXPENSE'
        AND is_archived = false
        AND (name ILIKE '%interest%' OR name ILIKE '%সুদ%' OR name ILIKE '%চার্জ%')
      ORDER BY sort_order ASC
      LIMIT 1;
    END IF;
    v_int_acc_id := COALESCE(v_int_acc_id, v_exp_acc_id);
  END IF;

  v_next_num := v_emi.billed_installments + 1;
  v_desc := COALESCE(
    NULLIF(btrim(COALESCE(p_description, '')), ''),
    v_emi.title || ' (EMI ' || v_next_num || '/' || v_emi.total_installments || ')'
  );

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_emi.family_id, COALESCE(p_client_tx_id, gen_random_uuid()),
    COALESCE(p_entry_date, CURRENT_DATE), 'EXPENSE', v_desc,
    v_caller.id, v_caller.id
  )
  RETURNING id INTO v_entry_id;

  -- Balanced double-entry lines:
  -- Dr. Expense Category (principal installment)
  -- Dr. Interest Category (optional EMI interest charge)
  -- Cr. Credit Card Liability (total added to card statement bill)
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, v_exp_acc_id, v_inst_paisa, 0);

  IF v_int_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_int_acc_id, v_int_paisa, 0);
  END IF;

  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, v_emi.card_account_id, 0, v_inst_paisa + v_int_paisa);

  UPDATE public.credit_card_emis
  SET billed_installments = v_next_num,
      default_interest_paisa = CASE WHEN v_int_paisa > 0 THEN v_int_paisa ELSE default_interest_paisa END,
      status = CASE WHEN v_next_num >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
      updated_at = now()
  WHERE id = v_emi.id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_credit_card_emi_installment(uuid, uuid, date, bigint, bigint, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_credit_card_emi_installment(uuid, uuid, date, bigint, bigint, uuid, uuid, text) TO authenticated;

-- Head-only delete for removing an EMI plan (posted ledger entries stay intact).
CREATE OR REPLACE FUNCTION public.delete_credit_card_emi(p_emi_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_emi public.credit_card_emis;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT * INTO v_emi FROM public.credit_card_emis WHERE id = p_emi_id;
  IF v_emi.id IS NULL THEN
    RETURN;
  END IF;
  v_caller := public.current_active_member(v_emi.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can delete credit card EMIs';
  END IF;
  DELETE FROM public.credit_card_emis WHERE id = p_emi_id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_credit_card_emi(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_credit_card_emi(uuid) TO authenticated;
