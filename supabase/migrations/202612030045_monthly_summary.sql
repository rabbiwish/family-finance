-- Monthly summary on the 1st (PLAN #12). pg_cron runs
-- public._send_monthly_summaries() at 03:00 UTC on the 1st (09:00 Dhaka). For
-- every family with entries last month it adds a FAMILY 'REMINDER'
-- notification (income, expense, surplus, top 3 categories, change vs the
-- month before) and asks the `budget-alert-push` Edge Function to push it.
-- monthly_summary_log makes it run once per family and month.

CREATE EXTENSION IF NOT EXISTS pg_cron;

ALTER TABLE public.families
  ADD COLUMN IF NOT EXISTS monthly_summary_enabled boolean NOT NULL DEFAULT true;

CREATE TABLE IF NOT EXISTS public.monthly_summary_log (
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  year_month text NOT NULL,
  notification_id uuid REFERENCES public.app_notifications (id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (family_id, year_month)
);

ALTER TABLE public.monthly_summary_log ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS monthly_summary_log_select_member ON public.monthly_summary_log;
CREATE POLICY monthly_summary_log_select_member
  ON public.monthly_summary_log
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.monthly_summary_log FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.monthly_summary_log FROM authenticated;

CREATE OR REPLACE FUNCTION public._bn_taka(p_paisa bigint)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT '৳' || translate(to_char(abs(p_paisa) / 100.0, 'FM999,999,999,990'), '0123456789', '০১২৩৪৫৬৭৮৯');
$$;

CREATE OR REPLACE FUNCTION public._send_monthly_summaries()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_month_start date := (date_trunc('month', (now() AT TIME ZONE 'Asia/Dhaka')::date) - interval '1 month')::date;
  v_month_end   date := (date_trunc('month', (now() AT TIME ZONE 'Asia/Dhaka')::date) - interval '1 day')::date;
  v_prev_start  date := (v_month_start - interval '1 month')::date;
  v_ym          text := to_char(v_month_start, 'YYYY-MM');
  v_month_name  text;
  f             record;
  v_income      bigint;
  v_expense     bigint;
  v_prev_exp    bigint;
  v_top         text;
  v_change      text;
  v_notif_id    uuid;
  v_sent        integer := 0;
BEGIN
  v_month_name := (ARRAY['জানুয়ারি','ফেব্রুয়ারি','মার্চ','এপ্রিল','মে','জুন','জুলাই','আগস্ট','সেপ্টেম্বর','অক্টোবর','নভেম্বর','ডিসেম্বর'])[extract(month FROM v_month_start)::int];

  FOR f IN
    SELECT fam.id
    FROM public.families fam
    WHERE fam.monthly_summary_enabled
      AND NOT EXISTS (SELECT 1 FROM public.monthly_summary_log l WHERE l.family_id = fam.id AND l.year_month = v_ym)
      AND EXISTS (
        SELECT 1 FROM public.journal_entries je
        WHERE je.family_id = fam.id AND je.status = 'POSTED'
          AND je.entry_date BETWEEN v_month_start AND v_month_end
      )
  LOOP
    BEGIN
      SELECT
        COALESCE(SUM(CASE WHEN a.account_type = 'INCOME' AND je.entry_date >= v_month_start THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)::bigint,
        COALESCE(SUM(CASE WHEN a.account_type = 'EXPENSE' AND je.entry_date >= v_month_start THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)::bigint,
        COALESCE(SUM(CASE WHEN a.account_type = 'EXPENSE' AND je.entry_date < v_month_start THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)::bigint
      INTO v_income, v_expense, v_prev_exp
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_entry_id
      JOIN public.accounts a ON a.id = jl.account_id
      WHERE je.family_id = f.id AND je.status = 'POSTED'
        AND je.entry_date BETWEEN v_prev_start AND v_month_end
        AND a.account_type IN ('INCOME', 'EXPENSE');

      SELECT string_agg(t.name || ' ' || public._bn_taka(t.amt), ', ' ORDER BY t.amt DESC)
      INTO v_top
      FROM (
        SELECT a.name, SUM(jl.debit_paisa - jl.credit_paisa)::bigint AS amt
        FROM public.journal_lines jl
        JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        JOIN public.accounts a ON a.id = jl.account_id
        WHERE je.family_id = f.id AND je.status = 'POSTED'
          AND je.entry_date BETWEEN v_month_start AND v_month_end
          AND a.account_type = 'EXPENSE'
        GROUP BY a.name
        HAVING SUM(jl.debit_paisa - jl.credit_paisa) > 0
        ORDER BY amt DESC
        LIMIT 3
      ) t;

      v_change := CASE
        WHEN v_prev_exp <= 0 THEN ''
        WHEN v_expense > v_prev_exp THEN ' আগের মাসের চেয়ে খরচ ' ||
          translate((round((v_expense - v_prev_exp) * 100.0 / v_prev_exp))::int::text, '0123456789', '০১২৩৪৫৬৭৮৯') || '% বেশি।'
        WHEN v_expense < v_prev_exp THEN ' আগের মাসের চেয়ে খরচ ' ||
          translate((round((v_prev_exp - v_expense) * 100.0 / v_prev_exp))::int::text, '0123456789', '০১২৩৪৫৬৭৮৯') || '% কম।'
        ELSE ' খরচ আগের মাসের সমান।'
      END;

      INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
      VALUES (
        v_month_name || ' মাসের হিসাব',
        'আয় ' || public._bn_taka(v_income) || ', খরচ ' || public._bn_taka(v_expense) ||
          ', ' || CASE WHEN v_income >= v_expense THEN 'সঞ্চয় ' ELSE 'ঘাটতি ' END || public._bn_taka(v_income - v_expense) || '।' ||
          v_change ||
          CASE WHEN v_top IS NOT NULL THEN ' বেশি খরচ: ' || v_top || '।' ELSE '' END,
        'REMINDER', 'FAMILY', f.id, '/reports?month=' || v_ym, NULL
      )
      RETURNING id INTO v_notif_id;

      INSERT INTO public.monthly_summary_log (family_id, year_month, notification_id)
      VALUES (f.id, v_ym, v_notif_id)
      ON CONFLICT DO NOTHING;

      PERFORM net.http_post(
        url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
        body := jsonb_build_object('notification_id', v_notif_id),
        headers := jsonb_build_object('Content-Type', 'application/json')
      );
      v_sent := v_sent + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'monthly summary skipped for %: %', f.id, SQLERRM;
    END;
  END LOOP;
  RETURN v_sent;
END;
$$;

REVOKE ALL ON FUNCTION public._send_monthly_summaries() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._bn_taka(bigint) FROM PUBLIC, anon;

-- 03:00 UTC on the 1st = 09:00 in Dhaka.
SELECT cron.unschedule('family-finance-monthly-summary')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'family-finance-monthly-summary');
SELECT cron.schedule('family-finance-monthly-summary', '0 3 1 * *', 'SELECT public._send_monthly_summaries();');

-- Settings for both family notifications (budget alerts + monthly summary).
CREATE OR REPLACE FUNCTION public.get_family_notification_settings(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.current_active_member(p_family_id) IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  RETURN (
    SELECT jsonb_build_object(
      'budget_alerts_enabled', f.budget_alerts_enabled,
      'monthly_summary_enabled', f.monthly_summary_enabled
    )
    FROM public.families f WHERE f.id = p_family_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_family_notification_settings(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_family_notification_settings(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_monthly_summary_enabled(p_family_id uuid, p_enabled boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only the family head can change the monthly summary';
  END IF;
  UPDATE public.families SET monthly_summary_enabled = COALESCE(p_enabled, true) WHERE id = p_family_id;
  RETURN COALESCE(p_enabled, true);
END;
$$;

REVOKE ALL ON FUNCTION public.set_monthly_summary_enabled(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_monthly_summary_enabled(uuid, boolean) TO authenticated;
