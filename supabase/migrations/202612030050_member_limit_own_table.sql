-- Fix for 202612030047: a nullable `family_members.monthly_limit_paisa`
-- column made `current_active_member(x) IS NOT NULL` false for everyone
-- (a row IS NOT NULL only when every field is non-null), so all 32 RLS
-- policies hid all data and the app showed "set up your family". The limit now
-- lives in its own table and the column is gone. Applied live 2026-12-22.

CREATE TABLE IF NOT EXISTS public.member_monthly_limits (
  member_id uuid PRIMARY KEY REFERENCES public.family_members (id) ON DELETE CASCADE,
  limit_paisa bigint NOT NULL CHECK (limit_paisa > 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.member_monthly_limits ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS member_monthly_limits_select ON public.member_monthly_limits;
CREATE POLICY member_monthly_limits_select ON public.member_monthly_limits
  FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.family_members fm
                 WHERE fm.id = member_id AND public.current_active_member(fm.family_id) IS NOT NULL));
REVOKE ALL ON public.member_monthly_limits FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.member_monthly_limits FROM authenticated;

ALTER TABLE public.family_members DROP COLUMN IF EXISTS monthly_limit_paisa;

CREATE OR REPLACE FUNCTION public._member_limit_after_line()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_entry     public.journal_entries;
  v_member    public.family_members;
  v_limit     bigint;
  v_ym        text;
  v_spent     bigint;
  v_threshold smallint;
  v_pct       int;
  v_title     text;
  v_body      text;
  v_notif_id  uuid;
  v_head_uid  uuid;
BEGIN
  BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.accounts WHERE id = NEW.account_id AND account_type = 'EXPENSE') THEN
      RETURN NULL;
    END IF;
    SELECT * INTO v_entry FROM public.journal_entries WHERE id = NEW.journal_entry_id;
    IF v_entry.id IS NULL OR v_entry.status <> 'POSTED' THEN
      RETURN NULL;
    END IF;
    SELECT * INTO v_member FROM public.family_members WHERE id = v_entry.attributed_member_id;
    SELECT limit_paisa INTO v_limit FROM public.member_monthly_limits WHERE member_id = v_member.id;
    IF v_member.id IS NULL OR v_limit IS NULL THEN
      RETURN NULL;
    END IF;
    v_ym := to_char(v_entry.entry_date, 'YYYY-MM');
    IF v_ym <> to_char((now() AT TIME ZONE 'Asia/Dhaka')::date, 'YYYY-MM') THEN
      RETURN NULL;
    END IF;

    v_spent := public._member_month_spent(v_member.id, v_entry.family_id, v_ym);
    IF v_spent >= v_limit THEN
      v_threshold := 100;
    ELSIF v_spent * 100 >= v_limit * 80 THEN
      v_threshold := 80;
    ELSE
      RETURN NULL;
    END IF;
    IF EXISTS (SELECT 1 FROM public.member_limit_alert_log
               WHERE member_id = v_member.id AND year_month = v_ym AND threshold = v_threshold) THEN
      RETURN NULL;
    END IF;

    INSERT INTO public.member_limit_alert_log (member_id, year_month, threshold)
    VALUES (v_member.id, v_ym, v_threshold) ON CONFLICT DO NOTHING;
    IF v_threshold = 100 THEN
      INSERT INTO public.member_limit_alert_log (member_id, year_month, threshold)
      VALUES (v_member.id, v_ym, 80) ON CONFLICT DO NOTHING;
    END IF;

    v_pct := (v_spent * 100 / v_limit)::int;
    v_body := 'এই মাসে খরচ ' || public._bn_taka(v_spent) || ' (সীমা ' || public._bn_taka(v_limit) || ')।';

    IF v_member.user_id IS NOT NULL THEN
      v_title := CASE WHEN v_threshold = 100
        THEN 'আপনার মাসিক খরচের সীমা শেষ'
        ELSE 'আপনার মাসিক সীমার ' || translate(v_pct::text, '0123456789', '০১২৩৪৫৬৭৮৯') || '% খরচ হয়েছে'
      END;
      INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
      VALUES (v_title, v_body, 'ALERT', 'USER', v_member.user_id, '/member-limits', NULL)
      RETURNING id INTO v_notif_id;
      PERFORM net.http_post(
        url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
        body := jsonb_build_object('notification_id', v_notif_id),
        headers := jsonb_build_object('Content-Type', 'application/json'));
    END IF;

    SELECT fm.user_id INTO v_head_uid FROM public.family_members fm
    WHERE fm.family_id = v_entry.family_id AND fm.role = 'HEAD' AND fm.is_active LIMIT 1;
    IF v_head_uid IS NOT NULL AND v_head_uid IS DISTINCT FROM v_member.user_id THEN
      v_title := v_member.display_name || CASE WHEN v_threshold = 100
        THEN '-এর মাসিক খরচের সীমা শেষ'
        ELSE '-এর মাসিক সীমার ' || translate(v_pct::text, '0123456789', '০১২৩৪৫৬৭৮৯') || '% খরচ হয়েছে'
      END;
      INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
      VALUES (v_title, v_body, 'ALERT', 'USER', v_head_uid, '/member-limits', NULL)
      RETURNING id INTO v_notif_id;
      PERFORM net.http_post(
        url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
        body := jsonb_build_object('notification_id', v_notif_id),
        headers := jsonb_build_object('Content-Type', 'application/json'));
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'member limit alert skipped: %', SQLERRM;
  END;
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_member_monthly_limit(p_member_id uuid, p_limit_paisa bigint)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_target public.family_members;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT * INTO v_target FROM public.family_members WHERE id = p_member_id;
  IF v_target.id IS NULL THEN
    RAISE EXCEPTION 'MEMBER_NOT_FOUND: Member not found';
  END IF;
  v_caller := public.current_active_member(v_target.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only the family head can set spending limits';
  END IF;
  IF COALESCE(p_limit_paisa, 0) <= 0 THEN
    DELETE FROM public.member_monthly_limits WHERE member_id = p_member_id;
  ELSE
    INSERT INTO public.member_monthly_limits (member_id, limit_paisa, updated_at)
    VALUES (p_member_id, p_limit_paisa, now())
    ON CONFLICT (member_id) DO UPDATE SET limit_paisa = EXCLUDED.limit_paisa, updated_at = now();
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_member_spending(p_family_id uuid, p_year_month text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF p_year_month IS NULL OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'member_id', fm.id,
           'display_name', fm.display_name,
           'role', fm.role,
           'limit_paisa', ml.limit_paisa,
           'spent_paisa', public._member_month_spent(fm.id, p_family_id, p_year_month)
         ) ORDER BY (fm.role = 'HEAD') DESC, fm.joined_at), '[]'::jsonb)
  INTO v_result
  FROM public.family_members fm
  LEFT JOIN public.member_monthly_limits ml ON ml.member_id = fm.id
  WHERE fm.family_id = p_family_id AND fm.is_active
    AND (v_caller.role = 'HEAD' OR fm.id = v_caller.id);
  RETURN v_result;
END;
$$;
