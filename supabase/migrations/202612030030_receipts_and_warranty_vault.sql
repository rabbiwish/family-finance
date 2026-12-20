-- =============================================================================
-- Migration 0030: Receipt Vault & Warranty Tracker (Phase 3 - Option 5)
-- =============================================================================
-- Creates private Supabase Storage bucket `receipts` (1 GB Free Tier) and
-- `public.entry_receipts` table to link compressed receipt photos and optional
-- warranty expiry dates to double-entry `journal_entries`.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'receipts',
  'receipts',
  false,
  5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

-- Storage RLS: active family members can read/upload/delete inside `{family_id}/...`
DROP POLICY IF EXISTS receipts_storage_select ON storage.objects;
CREATE POLICY receipts_storage_select ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

DROP POLICY IF EXISTS receipts_storage_insert ON storage.objects;
CREATE POLICY receipts_storage_insert ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

DROP POLICY IF EXISTS receipts_storage_delete ON storage.objects;
CREATE POLICY receipts_storage_delete ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

CREATE TABLE IF NOT EXISTS public.entry_receipts (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id           uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  entry_id            uuid REFERENCES public.journal_entries(id) ON DELETE CASCADE,
  storage_path        text NOT NULL,
  merchant_name       text,
  amount_paisa        bigint NOT NULL DEFAULT 0 CHECK (amount_paisa >= 0),
  entry_date          date NOT NULL DEFAULT CURRENT_DATE,
  warranty_months     integer CHECK (warranty_months IS NULL OR warranty_months BETWEEN 1 AND 120),
  warranty_expires_on date,
  note                text,
  created_by          uuid NOT NULL REFERENCES auth.users(id),
  created_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_family_date
  ON public.entry_receipts (family_id, entry_date DESC);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_entry
  ON public.entry_receipts (entry_id);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_warranty
  ON public.entry_receipts (family_id, warranty_expires_on)
  WHERE warranty_expires_on IS NOT NULL;

ALTER TABLE public.entry_receipts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS entry_receipts_select ON public.entry_receipts;
CREATE POLICY entry_receipts_select ON public.entry_receipts
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS entry_receipts_insert ON public.entry_receipts;
CREATE POLICY entry_receipts_insert ON public.entry_receipts
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.current_active_member(family_id) IS NOT NULL
    AND created_by = auth.uid()
  );

DROP POLICY IF EXISTS entry_receipts_update ON public.entry_receipts;
CREATE POLICY entry_receipts_update ON public.entry_receipts
  FOR UPDATE
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS entry_receipts_delete ON public.entry_receipts;
CREATE POLICY entry_receipts_delete ON public.entry_receipts
  FOR DELETE
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'entry_receipts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.entry_receipts;
  END IF;
END $$;
