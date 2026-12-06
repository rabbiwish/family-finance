-- Period reports: the same report as get_monthly_report (P&L for a date
-- range, balance sheet at its end, per-member summary, trend) for any
-- DAY / WEEK / MONTH / YEAR range. The trend has the 6 periods of the same
-- kind that end with the requested one.

CREATE OR REPLACE FUNCTION public.get_period_report(
  p_family_id uuid,
  p_period text,
  p_start date,
  p_end date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller                      public.family_members;
  v_step                        interval;
  v_label_format                text;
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

  IF p_period IS NULL OR p_period NOT IN ('DAY', 'WEEK', 'MONTH', 'YEAR') THEN
    RAISE EXCEPTION 'INVALID_PERIOD: period must be DAY, WEEK, MONTH or YEAR';
  END IF;

  IF p_start IS NULL OR p_end IS NULL OR p_end < p_start
    OR p_end - p_start > 366 THEN
    RAISE EXCEPTION 'INVALID_RANGE: start/end are required, end >= start, at most one year';
  END IF;

  v_month_start    := p_start;
  v_month_end      := p_end;
  v_prev_month_end := (p_start - interval '1 day')::date;
  v_step := CASE p_period
    WHEN 'DAY' THEN interval '1 day'
    WHEN 'WEEK' THEN interval '7 days'
    WHEN 'MONTH' THEN interval '1 month'
    ELSE interval '1 year'
  END;
  v_label_format := CASE p_period
    WHEN 'MONTH' THEN 'YYYY-MM'
    WHEN 'YEAR' THEN 'YYYY'
    ELSE 'YYYY-MM-DD'
  END;

  -- A month range is locked when that month is locked; other ranges are
  -- reported as open.
  IF p_period = 'MONTH' THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.monthly_locks AS ml
      WHERE ml.family_id = p_family_id
        AND ml.year_month = to_char(p_start, 'YYYY-MM')
    )
    INTO v_is_locked;
  END IF;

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

  -- 6 consecutive periods of the same kind ending with the requested one.
  WITH buckets AS (
    SELECT
      gs::date AS b_start,
      (gs + v_step - interval '1 day')::date AS b_end
    FROM generate_series(
      (p_start - v_step * 5)::timestamp,
      p_start::timestamp,
      v_step
    ) AS gs
  ),
  lines AS (
    SELECT je.entry_date, a.account_type, jl.debit_paisa, jl.credit_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'year_month', to_char(t.b_start, v_label_format),
        'income_paisa', t.income_paisa,
        'expense_paisa', t.expense_paisa,
        'net_worth_paisa', t.net_worth_paisa
      )
      ORDER BY t.b_start ASC
    ),
    '[]'::jsonb
  )
  INTO v_six_month_trend
  FROM (
    SELECT
      b.b_start,
      COALESCE(SUM(CASE WHEN l.account_type = 'INCOME' AND l.entry_date BETWEEN b.b_start AND b.b_end
        THEN l.credit_paisa - l.debit_paisa ELSE 0 END), 0)::bigint AS income_paisa,
      COALESCE(SUM(CASE WHEN l.account_type = 'EXPENSE' AND l.entry_date BETWEEN b.b_start AND b.b_end
        THEN l.debit_paisa - l.credit_paisa ELSE 0 END), 0)::bigint AS expense_paisa,
      COALESCE(SUM(CASE
        WHEN l.account_type = 'ASSET' AND l.entry_date <= b.b_end THEN l.debit_paisa - l.credit_paisa
        WHEN l.account_type = 'LIABILITY' AND l.entry_date <= b.b_end THEN l.debit_paisa - l.credit_paisa
        ELSE 0 END), 0)::bigint AS net_worth_paisa
    FROM buckets AS b
    LEFT JOIN lines AS l
      ON l.entry_date <= b.b_end
    GROUP BY b.b_start
  ) AS t;

  RETURN jsonb_build_object(
    'year_month', to_char(p_start, 'YYYY-MM'),
    'period', p_period,
    'period_start', to_char(p_start, 'YYYY-MM-DD'),
    'period_end', to_char(p_end, 'YYYY-MM-DD'),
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


REVOKE ALL ON FUNCTION public.get_period_report(uuid, text, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_period_report(uuid, text, date, date) TO authenticated;
