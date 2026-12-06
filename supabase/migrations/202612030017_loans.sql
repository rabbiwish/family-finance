-- Loans: settings for LIABILITY (LOAN) accounts (lender, original amount, rate,
-- instalment amount and due day, end date). The ledger side already exists:
-- borrowing is LOAN_BORROW and repayment (with interest as an expense) is
-- LOAN_REPAYMENT, so this migration only stores the loan details.

CREATE TABLE public.loans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  lender_name text NOT NULL DEFAULT '',
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  interest_rate_percent numeric(7, 3) NOT NULL DEFAULT 0 CHECK (interest_rate_percent >= 0),
  installment_paisa bigint NOT NULL DEFAULT 0 CHECK (installment_paisa >= 0),
  due_day smallint NOT NULL DEFAULT 10 CHECK (due_day BETWEEN 1 AND 31),
  start_date date,
  end_date date,
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_loans_family ON public.loans (family_id);

ALTER TABLE public.loans ENABLE ROW LEVEL SECURITY;

CREATE POLICY loans_select_active_member
  ON public.loans
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.loans FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.loans FROM authenticated;

-- save_loan: create (p_loan_id NULL) or edit every setting.
-- Create keys: account_id (link an existing LOAN account) or name + owner_member_id
-- + opening_owed_paisa/opening_date (a loan already running with a balance).
CREATE OR REPLACE FUNCTION public.save_loan(
  p_family_id uuid,
  p_loan_id uuid,
  p_data jsonb,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_existing    public.loans;
  v_account     public.accounts;
  v_account_id  uuid;
  v_owner_id    uuid;
  v_name        text;
  v_lender      text;
  v_principal   bigint;
  v_rate        numeric;
  v_installment bigint;
  v_due         int;
  v_start       date;
  v_end         date;
  v_opening     bigint;
  v_opening_dt  date;
  v_equity_id   uuid;
  v_entry_id    uuid;
  v_loan_id     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage loans';
  END IF;

  IF p_loan_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.loans AS l
    WHERE l.id = p_loan_id AND l.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'LOAN_NOT_FOUND: Loan not found';
    END IF;
  END IF;

  v_lender := COALESCE(btrim(p_data->>'lender_name'), v_existing.lender_name, '');
  v_principal := COALESCE((p_data->>'principal_paisa')::bigint, v_existing.principal_paisa, 0);
  v_rate := COALESCE((p_data->>'interest_rate_percent')::numeric, v_existing.interest_rate_percent, 0);
  v_installment := COALESCE((p_data->>'installment_paisa')::bigint, v_existing.installment_paisa, 0);
  v_due := COALESCE((p_data->>'due_day')::int, v_existing.due_day, 10);
  v_start := CASE WHEN p_data ? 'start_date' THEN NULLIF(p_data->>'start_date', '')::date ELSE v_existing.start_date END;
  v_end := CASE WHEN p_data ? 'end_date' THEN NULLIF(p_data->>'end_date', '')::date ELSE v_existing.end_date END;
  IF v_principal < 0 OR v_rate < 0 OR v_installment < 0 OR v_due NOT BETWEEN 1 AND 31 THEN
    RAISE EXCEPTION 'INVALID_INPUT: amounts must be >= 0 and the due day between 1 and 31';
  END IF;
  IF v_start IS NOT NULL AND v_end IS NOT NULL AND v_end < v_start THEN
    RAISE EXCEPTION 'INVALID_INPUT: end date must not be before the start date';
  END IF;

  IF p_loan_id IS NOT NULL THEN
    v_name := NULLIF(btrim(COALESCE(p_data->>'name', ''), E' \t\r\n'), '');
    IF v_name IS NOT NULL THEN
      UPDATE public.accounts SET name = v_name WHERE id = v_existing.account_id;
    END IF;
    UPDATE public.loans
    SET
      lender_name = v_lender,
      principal_paisa = v_principal,
      interest_rate_percent = v_rate,
      installment_paisa = v_installment,
      due_day = v_due,
      start_date = v_start,
      end_date = v_end,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_loan_id;
    RETURN p_loan_id;
  END IF;

  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'LIABILITY' AND v_account.subtype = 'LOAN') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a loan account can be linked';
    END IF;
    IF EXISTS (SELECT 1 FROM public.loans AS l WHERE l.account_id = v_account_id) THEN
      RAISE EXCEPTION 'LOAN_ALREADY_LINKED: This account already has loan settings';
    END IF;
  ELSE
    v_name := btrim(COALESCE(p_data->>'name', ''), E' \t\r\n');
    IF v_name = '' THEN
      RAISE EXCEPTION 'INVALID_INPUT: Loan name must be non-blank';
    END IF;
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    v_opening := COALESCE((p_data->>'opening_owed_paisa')::bigint, 0);
    IF v_opening < 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Opening amount must be >= 0';
    END IF;
    v_opening_dt := COALESCE(NULLIF(p_data->>'opening_date', '')::date, CURRENT_DATE);

    IF v_opening > 0 THEN
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_dt);
      SELECT a.id INTO v_equity_id
      FROM public.accounts AS a
      WHERE a.family_id = p_family_id
        AND a.account_type = 'EQUITY'
        AND a.subtype = 'SYSTEM_EQUITY'
        AND a.name = 'Opening Balance Equity'
        AND a.is_system = true
      LIMIT 1;
      IF v_equity_id IS NULL THEN
        RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
      END IF;
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'LIABILITY', 'LOAN', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF v_opening > 0 THEN
      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, COALESCE(p_client_tx_id, gen_random_uuid()), v_opening_dt,
        'OPENING_BALANCE', 'Opening balance: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_equity_id, v_opening, 0),
        (v_entry_id, v_account_id, 0, v_opening);
    END IF;
  END IF;

  INSERT INTO public.loans (
    family_id, account_id, lender_name, principal_paisa, interest_rate_percent,
    installment_paisa, due_day, start_date, end_date, notes, created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_lender, v_principal, v_rate,
    v_installment, v_due, v_start, v_end, COALESCE(p_data->>'notes', ''), v_caller.id
  )
  RETURNING id INTO v_loan_id;

  RETURN v_loan_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_loan(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_loan(uuid, uuid, jsonb, uuid) TO authenticated;

-- delete_loan: removes only the settings; the account and ledger stay.
CREATE OR REPLACE FUNCTION public.delete_loan(
  p_loan_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_loan   public.loans;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_loan FROM public.loans WHERE id = p_loan_id FOR UPDATE;
  IF v_loan.id IS NULL THEN
    RAISE EXCEPTION 'LOAN_NOT_FOUND: Loan not found';
  END IF;

  v_caller := public.current_active_member(v_loan.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage loans';
  END IF;

  DELETE FROM public.loans WHERE id = v_loan.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_loan(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_loan(uuid) TO authenticated;
