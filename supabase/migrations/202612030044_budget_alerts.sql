-- Budget alerts (PLAN #9): when a posted expense makes a category reach 80 %
-- or 100 % of its budget for the current month, add a family notification and
-- ask the `budget-alert-push` Edge Function to push it to the family's phones.
-- Works for every way an entry is posted (app, other members, SMS/AI auto
-- entry) because it runs as a trigger on journal_lines. Each threshold fires
-- once per category per month. A failure here never blocks the ledger write.

CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

ALTER TABLE public.families
  ADD COLUMN IF NOT EXISTS budget_alerts_enabled boolean NOT NULL DEFAULT true;

CREATE TABLE IF NOT EXISTS public.budget_alert_log (
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  year_month text NOT NULL,
  account_id uuid NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  threshold smallint NOT NULL CHECK (threshold IN (80, 100)),
  spent_paisa bigint NOT NULL DEFAULT 0,
  budget_paisa bigint NOT NULL DEFAULT 0,
  notification_id uuid REFERENCES public.app_notifications (id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (family_id, year_month, account_id, threshold)
);

ALTER TABLE public.budget_alert_log ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS budget_alert_log_select_member ON public.budget_alert_log;
CREATE POLICY budget_alert_log_select_member
  ON public.budget_alert_log
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.budget_alert_log FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.budget_alert_log FROM authenticated;

CREATE OR REPLACE FUNCTION public._budget_alert_after_line()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_entry     public.journal_entries;
  v_acc       public.accounts;
  v_ym        text;
  v_today_ym  text;
  v_budget    bigint;
  v_spent     bigint;
  v_threshold smallint;
  v_user_id   uuid;
  v_notif_id  uuid;
  v_pct       int;
BEGIN
  BEGIN
    SELECT * INTO v_entry FROM public.journal_entries WHERE id = NEW.journal_entry_id;
    IF v_entry.id IS NULL OR v_entry.status <> 'POSTED' THEN
      RETURN NULL;
    END IF;

    SELECT * INTO v_acc FROM public.accounts WHERE id = NEW.account_id;
    IF v_acc.account_type <> 'EXPENSE' THEN
      RETURN NULL;
    END IF;

    IF NOT COALESCE((SELECT f.budget_alerts_enabled FROM public.families f WHERE f.id = v_entry.family_id), false) THEN
      RETURN NULL;
    END IF;

    v_ym := to_char(v_entry.entry_date, 'YYYY-MM');
    v_today_ym := to_char((now() AT TIME ZONE 'Asia/Dhaka')::date, 'YYYY-MM');
    IF v_ym <> v_today_ym THEN
      RETURN NULL;  -- only the running month
    END IF;

    SELECT mb.budget_paisa INTO v_budget
    FROM public.monthly_budgets mb
    WHERE mb.family_id = v_entry.family_id AND mb.year_month = v_ym AND mb.account_id = v_acc.id;
    IF v_budget IS NULL OR v_budget <= 0 THEN
      RETURN NULL;
    END IF;

    SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint INTO v_spent
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_acc.id
      AND je.status = 'POSTED'
      AND to_char(je.entry_date, 'YYYY-MM') = v_ym;

    IF v_spent >= v_budget THEN
      v_threshold := 100;
    ELSIF v_spent * 100 >= v_budget * 80 THEN
      v_threshold := 80;
    ELSE
      RETURN NULL;
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.budget_alert_log l
      WHERE l.family_id = v_entry.family_id AND l.year_month = v_ym
        AND l.account_id = v_acc.id AND l.threshold = v_threshold
    ) THEN
      RETURN NULL;
    END IF;

    v_pct := (v_spent * 100 / v_budget)::int;
    SELECT fm.user_id INTO v_user_id FROM public.family_members fm WHERE fm.id = v_entry.created_by_member_id;

    INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
    VALUES (
      CASE WHEN v_threshold = 100
        THEN 'বাজেট শেষ: ' || v_acc.name
        ELSE 'বাজেটের ' || v_pct || '% খরচ: ' || v_acc.name
      END,
      'এই মাসে খরচ ৳' || to_char(v_spent / 100.0, 'FM999,999,999,990') ||
        ' (বাজেট ৳' || to_char(v_budget / 100.0, 'FM999,999,999,990') || ')।' ||
        CASE WHEN v_threshold = 100 THEN ' বাজেট ছাড়িয়ে গেছে।' ELSE ' সাবধানে খরচ করুন।' END,
      'ALERT', 'FAMILY', v_entry.family_id, '/planning?tab=0', v_user_id
    )
    RETURNING id INTO v_notif_id;

    INSERT INTO public.budget_alert_log (family_id, year_month, account_id, threshold, spent_paisa, budget_paisa, notification_id)
    VALUES (v_entry.family_id, v_ym, v_acc.id, v_threshold, v_spent, v_budget, v_notif_id)
    ON CONFLICT DO NOTHING;
    -- Jumping straight past 100 % also counts as the 80 % alert.
    IF v_threshold = 100 THEN
      INSERT INTO public.budget_alert_log (family_id, year_month, account_id, threshold, spent_paisa, budget_paisa)
      VALUES (v_entry.family_id, v_ym, v_acc.id, 80, v_spent, v_budget)
      ON CONFLICT DO NOTHING;
    END IF;

    PERFORM net.http_post(
      url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
      body := jsonb_build_object('notification_id', v_notif_id),
      headers := jsonb_build_object('Content-Type', 'application/json')
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'budget alert skipped: %', SQLERRM;
  END;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public._budget_alert_after_line() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_budget_alert_after_line ON public.journal_lines;
CREATE TRIGGER trg_budget_alert_after_line
  AFTER INSERT ON public.journal_lines
  FOR EACH ROW
  WHEN (NEW.debit_paisa > 0)
  EXECUTE FUNCTION public._budget_alert_after_line();

-- Head turns budget alerts on/off for the family.
CREATE OR REPLACE FUNCTION public.set_budget_alerts_enabled(p_family_id uuid, p_enabled boolean)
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
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only the family head can change budget alerts';
  END IF;
  UPDATE public.families SET budget_alerts_enabled = COALESCE(p_enabled, true) WHERE id = p_family_id;
  RETURN COALESCE(p_enabled, true);
END;
$$;

REVOKE ALL ON FUNCTION public.set_budget_alerts_enabled(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_budget_alerts_enabled(uuid, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_budget_alerts_enabled(p_family_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.current_active_member(p_family_id) IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  RETURN COALESCE((SELECT budget_alerts_enabled FROM public.families WHERE id = p_family_id), true);
END;
$$;

REVOKE ALL ON FUNCTION public.get_budget_alerts_enabled(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_budget_alerts_enabled(uuid) TO authenticated;
