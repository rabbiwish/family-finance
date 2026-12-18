-- Account-wise bank statement RPC with exact Opening Balance, per-account
-- movement (including split payments & transfer fees), chronological Running
-- Balance, and Closing Balance.

CREATE OR REPLACE FUNCTION public.get_account_statement(
  p_family_id uuid,
  p_account_id uuid,
  p_start_date date,
  p_end_date date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_member         public.family_members;
  v_acc            public.accounts;
  v_is_liability   boolean;
  v_opening_paisa  bigint := 0;
  v_current_paisa  bigint := 0;
  v_total_in       bigint := 0;
  v_total_out      bigint := 0;
  v_closing_paisa  bigint := 0;
  v_entries        jsonb := '[]'::jsonb;
BEGIN
  SELECT *
  INTO v_member
  FROM public.family_members AS fm
  WHERE fm.family_id = p_family_id
    AND fm.user_id = auth.uid()
    AND fm.is_active = true
  LIMIT 1;

  IF v_member.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_start_date IS NULL OR p_end_date IS NULL OR p_start_date > p_end_date THEN
    RAISE EXCEPTION 'INVALID_INPUT: start_date must be on or before end_date';
  END IF;

  SELECT *
  INTO v_acc
  FROM public.accounts AS a
  WHERE a.id = p_account_id
    AND a.family_id = p_family_id
  LIMIT 1;

  IF v_acc.id IS NULL THEN
    RAISE EXCEPTION 'NOT_FOUND: Account does not exist in this family';
  END IF;

  IF v_acc.account_type NOT IN ('ASSET', 'LIABILITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Statement is only supported for ASSET and LIABILITY accounts';
  END IF;

  v_is_liability := (v_acc.account_type = 'LIABILITY');

  SELECT COALESCE(
    SUM(
      CASE
        WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
        ELSE jl.debit_paisa - jl.credit_paisa
      END
    ),
    0
  )::bigint
  INTO v_opening_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date < p_start_date;

  WITH entry_deltas AS (
    SELECT
      je.id,
      je.entry_date,
      je.created_at,
      je.tx_kind,
      COALESCE(je.description, '') AS description,
      je.attributed_member_id,
      COALESCE(fm.display_name, '') AS member_name,
      SUM(
        CASE
          WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
          ELSE jl.debit_paisa - jl.credit_paisa
        END
      )::bigint AS delta_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    LEFT JOIN public.family_members AS fm ON fm.id = je.attributed_member_id
    WHERE jl.account_id = p_account_id
      AND je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN p_start_date AND p_end_date
    GROUP BY
      je.id,
      je.entry_date,
      je.created_at,
      je.tx_kind,
      je.description,
      je.attributed_member_id,
      fm.display_name
  ),
  with_running AS (
    SELECT
      ed.*,
      (
        v_opening_paisa + SUM(ed.delta_paisa) OVER (
          ORDER BY ed.entry_date ASC, ed.created_at ASC, ed.id ASC
          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )
      )::bigint AS running_balance_paisa,
      COALESCE(
        (
          SELECT other_a.name
          FROM public.journal_lines AS ojl
          JOIN public.accounts AS other_a ON other_a.id = ojl.account_id
          WHERE ojl.journal_entry_id = ed.id
            AND ojl.account_id <> p_account_id
          ORDER BY
            CASE
              WHEN ed.tx_kind = 'EXPENSE' AND other_a.account_type = 'EXPENSE' THEN 0
              WHEN ed.tx_kind = 'INCOME' AND other_a.account_type = 'INCOME' THEN 0
              WHEN ed.tx_kind = 'TRANSFER' AND other_a.account_type <> 'EXPENSE' THEN 0
              WHEN other_a.account_type NOT IN ('EQUITY', 'EXPENSE') THEN 1
              WHEN other_a.account_type = 'EXPENSE' THEN 2
              ELSE 3
            END ASC,
            GREATEST(ojl.debit_paisa, ojl.credit_paisa) DESC,
            other_a.name ASC
          LIMIT 1
        ),
        v_acc.name
      ) AS counterparty_name,
      COALESCE(
        (
          SELECT SUM(fjl.debit_paisa)::bigint
          FROM public.journal_lines AS fjl
          JOIN public.accounts AS fa ON fa.id = fjl.account_id
          WHERE fjl.journal_entry_id = ed.id
            AND ed.tx_kind = 'TRANSFER'
            AND fjl.debit_paisa > 0
            AND fa.account_type = 'EXPENSE'
        ),
        0
      )::bigint AS fee_paisa,
      (
        (
          SELECT COUNT(DISTINCT sjl.account_id)
          FROM public.journal_lines AS sjl
          JOIN public.accounts AS sa ON sa.id = sjl.account_id
          WHERE sjl.journal_entry_id = ed.id
            AND sjl.credit_paisa > 0
            AND sa.account_type IN ('ASSET', 'LIABILITY')
        ) > 1
      ) AS is_split
    FROM entry_deltas AS ed
  )
  SELECT
    COALESCE(SUM(CASE WHEN wr.delta_paisa > 0 THEN wr.delta_paisa ELSE 0 END), 0)::bigint,
    COALESCE(SUM(CASE WHEN wr.delta_paisa < 0 THEN -wr.delta_paisa ELSE 0 END), 0)::bigint,
    (v_opening_paisa + COALESCE(SUM(wr.delta_paisa), 0))::bigint,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', wr.id,
          'entry_date', wr.entry_date,
          'created_at', wr.created_at,
          'tx_kind', wr.tx_kind,
          'counterparty_name', wr.counterparty_name,
          'description', wr.description,
          'attributed_member_id', wr.attributed_member_id,
          'member_name', wr.member_name,
          'delta_paisa', wr.delta_paisa,
          'running_balance_paisa', wr.running_balance_paisa,
          'fee_paisa', wr.fee_paisa,
          'is_split', wr.is_split
        )
        ORDER BY wr.entry_date DESC, wr.created_at DESC, wr.id DESC
      ),
      '[]'::jsonb
    )
  INTO v_total_in, v_total_out, v_closing_paisa, v_entries
  FROM with_running AS wr;

  SELECT COALESCE(
    SUM(
      CASE
        WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
        ELSE jl.debit_paisa - jl.credit_paisa
      END
    ),
    0
  )::bigint
  INTO v_current_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = p_family_id
    AND je.status = 'POSTED';

  RETURN jsonb_build_object(
    'account', jsonb_build_object(
      'id', v_acc.id,
      'name', v_acc.name,
      'account_type', v_acc.account_type,
      'subtype', v_acc.subtype,
      'balance_paisa', v_current_paisa,
      'is_archived', v_acc.is_archived
    ),
    'start_date', p_start_date,
    'end_date', p_end_date,
    'opening_balance_paisa', v_opening_paisa,
    'total_in_paisa', v_total_in,
    'total_out_paisa', v_total_out,
    'closing_balance_paisa', v_closing_paisa,
    'entries', v_entries
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_account_statement(uuid, uuid, date, date) TO authenticated;
