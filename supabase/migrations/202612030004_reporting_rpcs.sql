-- Dashboard summary and monthly cumulative reporting RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql, 202612030002_onboarding_rpcs.sql,
-- and 202612030003_ledger_rpcs.sql (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. get_dashboard_summary
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_dashboard_summary(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller               public.family_members;
  v_month_start          date;
  v_month_end            date;
  v_prev_month_end       date;
  v_total_assets_paisa   bigint := 0;
  v_total_liab_paisa     bigint := 0;
  v_net_worth_paisa      bigint := 0;
  v_prev_net_worth_paisa bigint := 0;
  v_month_income_paisa   bigint := 0;
  v_month_expense_paisa  bigint := 0;
  v_month_surplus_paisa  bigint := 0;
  v_accounts             jsonb;
  v_spending_by_category jsonb;
  v_recent_entries       jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  -- Cumulative balance sheet figures as of v_month_end / v_prev_month_end and monthly P&L.
  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET' AND je.entry_date <= v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint
  INTO
    v_total_assets_paisa,
    v_total_liab_paisa,
    v_prev_net_worth_paisa,
    v_month_income_paisa,
    v_month_expense_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_net_worth_paisa     := v_total_assets_paisa - v_total_liab_paisa;
  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;

  -- Active ASSET/LIABILITY accounts plus any archived or inactive-member account
  -- carrying a non-zero cumulative balance as of v_month_end.
  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'is_archived', a.is_archived,
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  -- Expense categories with net spend > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spending_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  -- Latest 10 POSTED journal entries across the family.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', re.id,
        'entry_date', to_char(re.entry_date, 'YYYY-MM-DD'),
        'tx_kind', re.tx_kind,
        'transfer_subtype', re.transfer_subtype,
        'description', re.description,
        'amount_paisa', re.amount_paisa,
        'primary_account_name', re.primary_account_name,
        'secondary_account_name', re.secondary_account_name,
        'attributed_member_id', re.attributed_member_id,
        'attributed_member_name', re.attributed_member_name,
        'created_by_member_id', re.created_by_member_id,
        'created_at', re.created_at
      )
      ORDER BY re.entry_date DESC, re.created_at DESC, re.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_recent_entries
  FROM (
    SELECT
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS amount_paisa,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'INCOME') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type <> 'EQUITY') DESC, jl2.debit_paisa DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS primary_account_name,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type = 'EQUITY') DESC, jl2.credit_paisa DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS secondary_account_name,
      je.attributed_member_id,
      am.display_name AS attributed_member_name,
      je.created_by_member_id,
      je.created_at
    FROM public.journal_entries AS je
    JOIN public.family_members AS am
      ON am.id = je.attributed_member_id
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
    GROUP BY
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      je.attributed_member_id,
      am.display_name,
      je.created_by_member_id,
      je.created_at
    ORDER BY je.entry_date DESC, je.created_at DESC, je.id DESC
    LIMIT 10
  ) AS re;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_assets_paisa', v_total_assets_paisa,
    'total_liabilities_paisa', v_total_liab_paisa,
    'net_worth_paisa', v_net_worth_paisa,
    'prev_month_net_worth_paisa', v_prev_net_worth_paisa,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'accounts', v_accounts,
    'spending_by_category', v_spending_by_category,
    'recent_entries', v_recent_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_summary(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. get_monthly_report
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_monthly_report(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller                      public.family_members;
  v_month_start                 date;
  v_month_end                   date;
  v_prev_month_end              date;
  v_is_locked                   boolean := false;
  v_month_income_paisa          bigint := 0;
  v_month_expense_paisa         bigint := 0;
  v_month_surplus_paisa         bigint := 0;
  v_prev_net_worth_paisa        bigint := 0;
  v_end_total_assets_paisa      bigint := 0;
  v_end_total_liabilities_paisa bigint := 0;
  v_end_total_equity_paisa      bigint := 0;
  v_end_net_worth_paisa         bigint := 0;
  v_is_balanced                 boolean := true;
  v_income_by_category          jsonb;
  v_spent_expense_categories    jsonb;
  v_unspent_expense_categories  jsonb;
  v_member_summary              jsonb;
  v_balance_sheet_accounts      jsonb;
  v_six_month_trend             jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  SELECT EXISTS (
    SELECT 1
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id
      AND ml.year_month = p_year_month
  )
  INTO v_is_locked;

  -- Monthly P&L and cumulative Balance Sheet totals (Assets, Liabilities, Equity + Retained Earnings).
  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET'
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY'
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EQUITY'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      + COALESCE(SUM(
        CASE
          WHEN a.account_type = 'INCOME'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EXPENSE'
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint
  INTO
    v_month_income_paisa,
    v_month_expense_paisa,
    v_prev_net_worth_paisa,
    v_end_total_assets_paisa,
    v_end_total_liabilities_paisa,
    v_end_total_equity_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;
  v_end_net_worth_paisa := v_end_total_assets_paisa - v_end_total_liabilities_paisa;
  v_is_balanced         := (v_end_total_assets_paisa = (v_end_total_liabilities_paisa + v_end_total_equity_paisa));

  -- Income categories with net income > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_income_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'INCOME'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0) > 0
  ) AS cat;

  -- Expense categories with net spend > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spent_expense_categories
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  -- Active EXPENSE categories with 0 net spend in the selected month.
  WITH month_expense_by_cat AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', a.id,
        'name', a.name
      )
      ORDER BY a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_unspent_expense_categories
  FROM public.accounts AS a
  LEFT JOIN month_expense_by_cat AS me
    ON me.account_id = a.id
  WHERE a.family_id = p_family_id
    AND a.account_type = 'EXPENSE'
    AND a.is_archived = false
    AND COALESCE(me.amount_paisa, 0) = 0;

  -- Per-member summary: income/expense by attributed_member_id; MEMBER_TRANSFER kept separate.
  WITH attributed_totals AS (
    SELECT
      je.attributed_member_id AS member_id,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
      ), 0)::bigint AS income_paisa,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
      ), 0)::bigint AS expense_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.account_type IN ('INCOME', 'EXPENSE')
    GROUP BY je.attributed_member_id
  ),
  transfer_totals AS (
    SELECT
      a.owner_member_id AS member_id,
      COALESCE(SUM(jl.credit_paisa), 0)::bigint AS sent_paisa,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS received_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND je.tx_kind = 'TRANSFER'
      AND je.transfer_subtype = 'MEMBER_TRANSFER'
      AND a.owner_member_id IS NOT NULL
    GROUP BY a.owner_member_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'member_id', m.id,
        'display_name', m.display_name,
        'is_active', m.is_active,
        'income_paisa', COALESCE(attr.income_paisa, 0)::bigint,
        'expense_paisa', COALESCE(attr.expense_paisa, 0)::bigint,
        'internal_transfer_sent_paisa', COALESCE(tt.sent_paisa, 0)::bigint,
        'internal_transfer_received_paisa', COALESCE(tt.received_paisa, 0)::bigint
      )
      ORDER BY (m.role = 'HEAD') DESC, m.is_active DESC, m.joined_at ASC, m.display_name ASC
    ),
    '[]'::jsonb
  )
  INTO v_member_summary
  FROM public.family_members AS m
  LEFT JOIN attributed_totals AS attr
    ON attr.member_id = m.id
  LEFT JOIN transfer_totals AS tt
    ON tt.member_id = m.id
  WHERE m.family_id = p_family_id
    AND (
      m.is_active = true
      OR COALESCE(attr.income_paisa, 0) <> 0
      OR COALESCE(attr.expense_paisa, 0) <> 0
      OR COALESCE(tt.sent_paisa, 0) <> 0
      OR COALESCE(tt.received_paisa, 0) <> 0
    );

  -- Balance sheet accounts as of v_month_end (preserving inactive-member / archived non-zero balances).
  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_balance_sheet_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  -- 6 consecutive months ending with p_year_month in chronological order.
  WITH trend_months AS (
    SELECT
      gs.month_start::date AS month_start,
      to_char(gs.month_start::date, 'YYYY-MM') AS year_month
    FROM generate_series(
      (v_month_start - interval '5 months')::timestamp,
      v_month_start::timestamp,
      interval '1 month'
    ) AS gs(month_start)
  ),
  monthly_deltas AS (
    SELECT
      date_trunc('month', je.entry_date::timestamp)::date AS entry_month,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
      ), 0)::bigint AS income_paisa,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
      ), 0)::bigint AS expense_paisa,
      (
        COALESCE(SUM(
          CASE WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
        ), 0)
        - COALESCE(SUM(
          CASE WHEN a.account_type = 'LIABILITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
        ), 0)
      )::bigint AS net_worth_delta_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
    GROUP BY date_trunc('month', je.entry_date::timestamp)::date
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'year_month', t.year_month,
        'income_paisa', t.income_paisa,
        'expense_paisa', t.expense_paisa,
        'net_worth_paisa', t.net_worth_paisa
      )
      ORDER BY t.month_start ASC
    ),
    '[]'::jsonb
  )
  INTO v_six_month_trend
  FROM (
    SELECT
      tm.month_start,
      tm.year_month,
      COALESCE(SUM(CASE WHEN md.entry_month = tm.month_start THEN md.income_paisa ELSE 0 END), 0)::bigint AS income_paisa,
      COALESCE(SUM(CASE WHEN md.entry_month = tm.month_start THEN md.expense_paisa ELSE 0 END), 0)::bigint AS expense_paisa,
      COALESCE(SUM(md.net_worth_delta_paisa), 0)::bigint AS net_worth_paisa
    FROM trend_months AS tm
    LEFT JOIN monthly_deltas AS md
      ON md.entry_month <= tm.month_start
    GROUP BY tm.month_start, tm.year_month
  ) AS t;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'is_locked', v_is_locked,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'prev_net_worth_paisa', v_prev_net_worth_paisa,
    'end_total_assets_paisa', v_end_total_assets_paisa,
    'end_total_liabilities_paisa', v_end_total_liabilities_paisa,
    'end_total_equity_paisa', v_end_total_equity_paisa,
    'end_net_worth_paisa', v_end_net_worth_paisa,
    'is_balanced', v_is_balanced,
    'income_by_category', v_income_by_category,
    'spent_expense_categories', v_spent_expense_categories,
    'unspent_expense_categories', v_unspent_expense_categories,
    'member_summary', v_member_summary,
    'balance_sheet_accounts', v_balance_sheet_accounts,
    'six_month_trend', v_six_month_trend
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_monthly_report(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_monthly_report(uuid, text) TO authenticated;
