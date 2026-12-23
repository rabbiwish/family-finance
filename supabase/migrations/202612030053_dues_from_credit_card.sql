-- PLAN #28: ধার-দেনা can use a credit card for LEND, REPAY and COLLECT.
-- Patches the account check inside record_personal_due (edit_personal_due goes
-- through it). Fails loudly if the expected text is not there.
DO $migration$
DECLARE
  v_def text;
  v_new text;
BEGIN
  SELECT replace(pg_get_functiondef(p.oid), E'\r\n', E'\n') INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'record_personal_due';

  v_new := regexp_replace(
    v_def,
    $re$IF NOT \(v_cash\.account_type = 'ASSET' AND v_cash\.subtype IN \('CASH', 'BANK', 'MFS'\)\) THEN[^\n]*\n[^\n]*\n\s*END IF;$re$,
    $new$IF NOT (
      (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS'))
      OR (v_cash.account_type = 'LIABILITY' AND v_cash.subtype = 'CREDIT_CARD'
          AND v_action IN ('LEND', 'REPAY', 'COLLECT'))
    ) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Choose a cash, bank or mobile wallet account';
    END IF;
    -- A person paying the card bill cannot pay more than is owed on the card.
    IF v_action = 'COLLECT' AND v_cash.subtype = 'CREDIT_CARD' AND p_amount_paisa > (
      SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_cash.id AND je.status = 'POSTED'
    ) THEN
      RAISE EXCEPTION 'CARD_OVERPAY: Amount is more than what is owed on the card';
    END IF;$new$);

  IF v_new = v_def THEN
    RAISE EXCEPTION 'record_personal_due account check not found';
  END IF;
  EXECUTE v_new;
END
$migration$;
