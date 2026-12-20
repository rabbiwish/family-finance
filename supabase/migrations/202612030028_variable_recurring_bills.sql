-- =============================================================================
-- Migration 0028: Allow Variable-Amount Recurring Bills (amount_paisa = 0)
-- =============================================================================
-- Utility bills (e.g., electricity, gas, water) vary each month. Allowing
-- `amount_paisa = 0` marks a recurring bill as a Variable Bill whose actual
-- amount is entered at payment time (`pay_recurring_bill` still enforces
-- `v_amount > 0` before posting to the double-entry ledger).

DO $$
DECLARE
  v_conname text;
BEGIN
  SELECT conname INTO v_conname
  FROM pg_constraint
  WHERE conrelid = 'public.recurring_bills'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) ILIKE '%amount_paisa%';

  IF v_conname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.recurring_bills DROP CONSTRAINT %I', v_conname);
  END IF;
END $$;

ALTER TABLE public.recurring_bills
  ADD CONSTRAINT recurring_bills_amount_paisa_check
  CHECK (amount_paisa >= 0);
