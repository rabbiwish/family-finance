-- Enable Supabase Realtime replication for ledger entries and accounts so
-- transactions posted by one family member automatically refresh balances on
-- every other family member's device.

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.journal_entries;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.accounts;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;
