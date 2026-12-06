-- Credit cards: the card limit is the bank's money, so it is never an asset.
-- A card is a LIABILITY (CREDIT_CARD) account whose balance is what the family owes.
-- credit_cards stores the card settings (bank, limit, statement and due day);
-- pay_credit_card_bill settles a bill and records late interest / fees as an expense.

CREATE TABLE public.credit_cards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  bank_name text NOT NULL DEFAULT '',
  credit_limit_paisa bigint NOT NULL DEFAULT 0 CHECK (credit_limit_paisa >= 0),
  statement_day smallint NOT NULL DEFAULT 26 CHECK (statement_day BETWEEN 1 AND 31),
  due_day smallint NOT NULL DEFAULT 10 CHECK (due_day BETWEEN 1 AND 31),
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_credit_cards_family ON public.credit_cards (family_id);

ALTER TABLE public.credit_cards ENABLE ROW LEVEL SECURITY;

CREATE POLICY credit_cards_select_active_member
  ON public.credit_cards
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.credit_cards FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.credit_cards FROM authenticated;

-- ---------------------------------------------------------------------------
-- save_credit_card: create (p_card_id NULL) or edit every setting.
-- Create keys: account_id (link an existing CREDIT_CARD account) or name +
-- owner_member_id + opening_owed_paisa/opening_date (new card already carrying a balance).
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.save_credit_card(
  p_family_id uuid,
  p_card_id uuid,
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
  v_existing    public.credit_cards;
  v_account     public.accounts;
  v_account_id  uuid;
  v_owner_id    uuid;
  v_name        text;
  v_bank        text;
  v_limit       bigint;
  v_stmt        int;
  v_due         int;
  v_opening     bigint;
  v_opening_dt  date;
  v_equity_id   uuid;
  v_entry_id    uuid;
  v_card_id     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage credit cards';
  END IF;

  IF p_card_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.credit_cards AS c
    WHERE c.id = p_card_id AND c.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
    END IF;
  END IF;

  v_bank := COALESCE(btrim(p_data->>'bank_name'), v_existing.bank_name, '');
  v_limit := COALESCE((p_data->>'credit_limit_paisa')::bigint, v_existing.credit_limit_paisa, 0);
  v_stmt := COALESCE((p_data->>'statement_day')::int, v_existing.statement_day, 26);
  v_due := COALESCE((p_data->>'due_day')::int, v_existing.due_day, 10);
  IF v_limit < 0 OR v_stmt NOT BETWEEN 1 AND 31 OR v_due NOT BETWEEN 1 AND 31 THEN
    RAISE EXCEPTION 'INVALID_INPUT: limit must be >= 0 and days must be between 1 and 31';
  END IF;

  IF p_card_id IS NOT NULL THEN
    v_name := NULLIF(btrim(COALESCE(p_data->>'name', ''), E' \t\r\n'), '');
    IF v_name IS NOT NULL THEN
      UPDATE public.accounts SET name = v_name WHERE id = v_existing.account_id;
    END IF;
    UPDATE public.credit_cards
    SET
      bank_name = v_bank,
      credit_limit_paisa = v_limit,
      statement_day = v_stmt,
      due_day = v_due,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_card_id;
    RETURN p_card_id;
  END IF;

  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'LIABILITY' AND v_account.subtype = 'CREDIT_CARD') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a credit card account can be linked';
    END IF;
    IF EXISTS (SELECT 1 FROM public.credit_cards AS c WHERE c.account_id = v_account_id) THEN
      RAISE EXCEPTION 'CREDIT_CARD_ALREADY_LINKED: This account already has card settings';
    END IF;
  ELSE
    v_name := btrim(COALESCE(p_data->>'name', ''), E' \t\r\n');
    IF v_name = '' THEN
      RAISE EXCEPTION 'INVALID_INPUT: Card name must be non-blank';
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
    VALUES (p_family_id, v_name, 'LIABILITY', 'CREDIT_CARD', v_owner_id, false)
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

  INSERT INTO public.credit_cards (
    family_id, account_id, bank_name, credit_limit_paisa, statement_day, due_day, notes,
    created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_bank, v_limit, v_stmt, v_due,
    COALESCE(p_data->>'notes', ''), v_caller.id
  )
  RETURNING id INTO v_card_id;

  RETURN v_card_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_credit_card(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_credit_card(uuid, uuid, jsonb, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- pay_credit_card_bill: Dr card (amount) + Dr expense (interest/fee), Cr bank (total).
-- With amount = 0 it books only the interest/fee as an expense from the bank account.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.pay_credit_card_bill(
  p_card_id uuid,
  p_from_account_id uuid,
  p_amount_paisa bigint,
  p_interest_paisa bigint,
  p_interest_account_id uuid,
  p_entry_date date,
  p_client_tx_id uuid,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card     public.credit_cards;
  v_caller   public.family_members;
  v_acc      public.accounts;
  v_from     public.accounts;
  v_int_acc  public.accounts;
  v_amount   bigint;
  v_interest bigint;
  v_owed     bigint;
  v_entry_id uuid;
  v_existing uuid;
  v_kind     public.tx_kind;
  v_subtype  public.transfer_subtype;
  v_desc     text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_card_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL OR p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: card, source account, date and client_tx_id are required';
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can pay credit card bills';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_amount := COALESCE(p_amount_paisa, 0);
  v_interest := COALESCE(p_interest_paisa, 0);
  IF v_amount < 0 OR v_interest < 0 OR v_amount + v_interest = 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Enter a bill amount and/or interest greater than zero';
  END IF;

  SELECT * INTO v_from FROM public.accounts WHERE id = p_from_account_id FOR UPDATE;
  IF v_from.id IS NULL OR v_from.family_id <> v_card.family_id
     OR NOT (v_from.account_type = 'ASSET' AND v_from.subtype IN ('CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Pay from a cash, bank or MFS account of this family';
  END IF;
  IF v_from.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  SELECT * INTO v_acc FROM public.accounts WHERE id = v_card.account_id FOR UPDATE;

  IF v_interest > 0 THEN
    IF p_interest_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: An expense category is required for interest / fees';
    END IF;
    SELECT * INTO v_int_acc FROM public.accounts WHERE id = p_interest_account_id;
    IF v_int_acc.id IS NULL OR v_int_acc.family_id <> v_card.family_id
       OR NOT (v_int_acc.account_type = 'EXPENSE' AND v_int_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an expense category';
    END IF;
  END IF;

  IF v_amount > 0 THEN
    SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
    INTO v_owed
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_card.account_id AND je.status = 'POSTED';
    IF v_amount > v_owed THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_OUTSTANDING: Payment is more than the amount owed on this card';
    END IF;
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_card.family_id, p_entry_date);

  IF v_amount > 0 THEN
    v_kind := 'TRANSFER';
    v_subtype := 'CREDIT_CARD_PAYMENT';
  ELSE
    v_kind := 'EXPENSE';
    v_subtype := NULL;
  END IF;
  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_acc.name);

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_card.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_acc.owner_member_id, v_from.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF v_amount > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_card.account_id, v_amount, 0);
  END IF;
  IF v_interest > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_account_id, v_interest, 0);
  END IF;
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_from_account_id, 0, v_amount + v_interest);

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
) TO authenticated;

-- ---------------------------------------------------------------------------
-- delete_credit_card: removes only the settings; the account and ledger stay.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.delete_credit_card(
  p_card_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card   public.credit_cards;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage credit cards';
  END IF;

  DELETE FROM public.credit_cards WHERE id = v_card.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_credit_card(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_credit_card(uuid) TO authenticated;
