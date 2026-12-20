-- =============================================================================
-- Migration 0027: Recurring Bills & 1-Tap Auto-Reminders
-- =============================================================================
-- Adds `public.recurring_bills` for scheduled family bills (rent, utilities,
-- school fees, internet, domestic help, DPS/subscriptions) and an atomic
-- `public.pay_recurring_bill` RPC that posts the double-entry expense via
-- `public.post_transaction` (including optional split payments) and marks the
-- bill paid for the current cycle.

CREATE TABLE IF NOT EXISTS public.recurring_bills (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id           uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  title               text NOT NULL CHECK (char_length(trim(title)) BETWEEN 1 AND 120),
  amount_paisa        bigint NOT NULL CHECK (amount_paisa > 0),
  category_account_id uuid NOT NULL REFERENCES public.accounts(id),
  payment_account_id  uuid NOT NULL REFERENCES public.accounts(id),
  frequency           text NOT NULL DEFAULT 'MONTHLY'
                      CHECK (frequency IN ('WEEKLY', 'MONTHLY', 'YEARLY')),
  due_day             integer NOT NULL CHECK (due_day BETWEEN 1 AND 31),
  due_month           integer CHECK (due_month IS NULL OR due_month BETWEEN 1 AND 12),
  remind_days_before  integer NOT NULL DEFAULT 1 CHECK (remind_days_before BETWEEN 0 AND 14),
  note                text,
  is_active           boolean NOT NULL DEFAULT true,
  last_paid_on        date,
  last_paid_entry_id  uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_by          uuid NOT NULL REFERENCES auth.users(id),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_recurring_bills_family
  ON public.recurring_bills (family_id, is_active, due_day);

ALTER TABLE public.recurring_bills ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS recurring_bills_select ON public.recurring_bills;
CREATE POLICY recurring_bills_select ON public.recurring_bills
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS recurring_bills_insert ON public.recurring_bills;
CREATE POLICY recurring_bills_insert ON public.recurring_bills
  FOR INSERT
  WITH CHECK (
    public.current_active_member(family_id) IS NOT NULL
    AND created_by = auth.uid()
  );

DROP POLICY IF EXISTS recurring_bills_update ON public.recurring_bills;
CREATE POLICY recurring_bills_update ON public.recurring_bills
  FOR UPDATE
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS recurring_bills_delete ON public.recurring_bills;
CREATE POLICY recurring_bills_delete ON public.recurring_bills
  FOR DELETE
  USING (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime so all family members immediately see paid/updated bills.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'recurring_bills'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.recurring_bills;
  END IF;
END $$;

-- Atomic 1-tap bill payment RPC (delegates double-entry posting & permissions
-- to public.post_transaction, supporting optional split payments).
CREATE OR REPLACE FUNCTION public.pay_recurring_bill(
  p_bill_id uuid,
  p_client_tx_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_override_amount_paisa bigint DEFAULT NULL,
  p_override_payment_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_bill public.recurring_bills%ROWTYPE;
  v_amount bigint;
  v_pay_account uuid;
  v_entry_date date;
  v_desc text;
  v_entry_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_bill
  FROM public.recurring_bills
  WHERE id = p_bill_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Recurring bill not found';
  END IF;

  IF public.current_active_member(v_bill.family_id) IS NULL THEN
    RAISE EXCEPTION 'Not an active member of this family';
  END IF;

  v_amount := COALESCE(p_override_amount_paisa, v_bill.amount_paisa);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero';
  END IF;

  v_pay_account := COALESCE(p_override_payment_account_id, v_bill.payment_account_id);
  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  v_desc := COALESCE(
    NULLIF(trim(COALESCE(p_note, '')), ''),
    NULLIF(trim(COALESCE(v_bill.note, '')), ''),
    v_bill.title
  );

  v_entry_id := public.post_transaction(
    p_family_id => v_bill.family_id,
    p_client_tx_id => p_client_tx_id,
    p_tx_kind => 'EXPENSE'::public.tx_kind,
    p_amount_paisa => v_amount,
    p_from_account_id => v_pay_account,
    p_to_account_id => v_bill.category_account_id,
    p_entry_date => v_entry_date,
    p_attributed_member_id => p_attributed_member_id,
    p_description => v_desc,
    p_funding_splits => p_funding_splits
  );

  UPDATE public.recurring_bills
  SET last_paid_on = v_entry_date,
      last_paid_entry_id = v_entry_id,
      updated_at = now()
  WHERE id = p_bill_id;

  RETURN jsonb_build_object(
    'bill_id', p_bill_id,
    'entry_id', v_entry_id,
    'paid_on', v_entry_date
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.pay_recurring_bill(
  uuid, uuid, date, bigint, uuid, uuid, text, jsonb
) TO authenticated;
