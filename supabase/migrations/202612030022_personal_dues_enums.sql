-- ধার-দেনা ও আমানত (personal dues), part 1: new enum values.
-- Kept in its own migration because a new enum value cannot be used in the
-- same transaction that adds it.

ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'RECEIVABLE';
ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'PAYABLE';
ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'DEPOSIT_HELD';
ALTER TYPE public.transfer_subtype ADD VALUE IF NOT EXISTS 'PERSONAL_DUE';
