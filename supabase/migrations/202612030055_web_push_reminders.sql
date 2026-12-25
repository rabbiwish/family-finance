-- #2 Notifications on iPhone and web.
-- A small queue for pushes that go to one person's devices without a row in
-- the in-app list: the "test this device" button, and the daily bill,
-- dues and warranty dates (Android schedules those on the phone itself, so
-- they are sent to web devices only).

CREATE TABLE IF NOT EXISTS public.direct_push_queue (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token_id     uuid REFERENCES public.device_push_tokens(id) ON DELETE CASCADE,
  kind         text NOT NULL CHECK (kind IN ('TEST', 'BILL', 'DUE', 'WARRANTY')),
  title        text NOT NULL,
  body         text NOT NULL,
  action_route text NOT NULL DEFAULT '/home',
  dedupe_key   text UNIQUE,
  created_at   timestamptz NOT NULL DEFAULT now(),
  claimed_at   timestamptz,
  sent_count   integer NOT NULL DEFAULT 0,
  failed_count integer NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS direct_push_queue_user_idx ON public.direct_push_queue (user_id, created_at);
CREATE INDEX IF NOT EXISTS direct_push_queue_token_idx ON public.direct_push_queue (token_id);
ALTER TABLE public.direct_push_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.direct_push_queue FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._send_direct_pushes()
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
  SELECT net.http_post(
    url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/direct-push',
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json')
  );
$$;
REVOKE ALL ON FUNCTION public._send_direct_pushes() FROM PUBLIC, anon, authenticated;

-- Sends a real notification to the caller's own device.
CREATE OR REPLACE FUNCTION public.send_test_push(p_token text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth'
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_token uuid;
  v_id    uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT id INTO v_token FROM public.device_push_tokens
  WHERE token = trim(p_token) AND user_id = v_uid AND is_active;
  IF v_token IS NULL THEN
    RAISE EXCEPTION 'DEVICE_NOT_REGISTERED: This device is not registered';
  END IF;
  IF (SELECT count(*) FROM public.direct_push_queue
      WHERE user_id = v_uid AND kind = 'TEST' AND created_at > now() - interval '1 hour') >= 10 THEN
    RAISE EXCEPTION 'TOO_MANY_TESTS: Try again later';
  END IF;
  INSERT INTO public.direct_push_queue (user_id, token_id, kind, title, body, action_route)
  VALUES (v_uid, v_token, 'TEST', 'নোটিফিকেশন ঠিকমতো কাজ করছে',
          'এই ডিভাইসে পরিবারের হিসাবের খবর এভাবেই আসবে।', '/notifications')
  RETURNING id INTO v_id;
  PERFORM public._send_direct_pushes();
  RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.send_test_push(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_test_push(text) TO authenticated;

-- A bill's due date in the week, month or year that contains p_day
-- (same rules as computeRecurringBillStatus in the app).
CREATE OR REPLACE FUNCTION public._bill_cycle_due(p_frequency text, p_due_day int, p_due_month int, p_day date)
RETURNS date LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  SELECT CASE p_frequency
    WHEN 'WEEKLY' THEN date_trunc('week', p_day)::date + (LEAST(GREATEST(p_due_day, 1), 7) - 1)
    ELSE (
      SELECT m + (LEAST(GREATEST(p_due_day, 1),
                        extract(day FROM (m + interval '1 month' - interval '1 day'))::int) - 1)
      FROM (SELECT CASE WHEN p_frequency = 'YEARLY'
        THEN make_date(extract(year FROM p_day)::int, LEAST(GREATEST(COALESCE(p_due_month, 1), 1), 12), 1)
        ELSE date_trunc('month', p_day)::date END AS m) s
    )
  END;
$$;
REVOKE ALL ON FUNCTION public._bill_cycle_due(text, int, int, date) FROM PUBLIC, anon, authenticated;

-- Queues the reminders for p_day, for members who have a web device.
CREATE OR REPLACE FUNCTION public._queue_web_date_reminders(
  p_day date DEFAULT (now() AT TIME ZONE 'Asia/Dhaka')::date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_count integer;
BEGIN
  WITH people AS (
    SELECT DISTINCT fm.user_id, fm.family_id
    FROM public.family_members fm
    JOIN public.device_push_tokens t ON t.user_id = fm.user_id AND t.is_active AND t.platform = 'web'
    WHERE fm.is_active
  ),
  bills AS (
    SELECT b.*, c.unit, public._bill_cycle_due(b.frequency, b.due_day, b.due_month, p_day) AS due,
      public._bill_cycle_due(b.frequency, b.due_day, b.due_month,
        (date_trunc(c.unit, p_day) + ('1 ' || c.unit)::interval)::date) AS next_due,
      COALESCE(date_trunc(c.unit, b.last_paid_on) = date_trunc(c.unit, p_day), false) AS paid
    FROM public.recurring_bills b
    CROSS JOIN LATERAL (SELECT CASE b.frequency WHEN 'WEEKLY' THEN 'week' WHEN 'YEARLY' THEN 'year' ELSE 'month' END AS unit) c
    WHERE b.is_active AND b.family_id IN (SELECT family_id FROM people)
  ),
  items AS (
    SELECT family_id, 'BILL' AS kind, id AS ref, 'আজকের বিল: ' || title AS title,
      CASE WHEN amount_paisa > 0 THEN public._bn_taka(amount_paisa) || ' ' ELSE '' END
        || 'আজ পরিশোধের তারিখ।' AS body, '/recurring-bills' AS route
    FROM bills WHERE due = p_day AND NOT paid
    UNION ALL
    SELECT family_id, 'BILL', id, 'আসন্ন বিল: ' || title,
      CASE WHEN amount_paisa > 0 THEN public._bn_taka(amount_paisa) || ', ' ELSE '' END
        || translate(remind_days_before::text, '0123456789', '০১২৩৪৫৬৭৮৯') || ' দিন পর পরিশোধের তারিখ।',
      '/recurring-bills'
    FROM bills
    WHERE remind_days_before > 0
      AND ((due - remind_days_before = p_day AND NOT paid) OR next_due - remind_days_before = p_day)
    UNION ALL
    SELECT c.family_id, 'DUE', c.id, 'আজ ' || c.name || '-এর সাথে ধার-দেনার তারিখ',
      CASE WHEN c.get_paisa > 0 THEN public._bn_taka(c.get_paisa) || ' ফেরত পাওয়ার কথা'
           ELSE public._bn_taka(c.give_paisa) || ' ফেরত দেওয়ার কথা' END, '/dues'
    FROM (
      SELECT pc.*,
        CASE WHEN receivable_account_id IS NULL THEN 0 ELSE public._personal_due_balance(receivable_account_id) END AS get_paisa,
        CASE WHEN payable_account_id IS NULL THEN 0 ELSE public._personal_due_balance(payable_account_id) END AS give_paisa
      FROM public.personal_contacts pc
      WHERE pc.due_date = p_day AND pc.family_id IN (SELECT family_id FROM people)
    ) c
    WHERE c.get_paisa > 0 OR c.give_paisa > 0
    UNION ALL
    SELECT r.family_id, 'WARRANTY', r.id,
      CASE WHEN r.warranty_expires_on - 1 = p_day THEN 'আগামীকাল ওয়ারেন্টি শেষ: ' ELSE 'ওয়ারেন্টির মেয়াদ শেষের পথে: ' END
        || COALESCE(NULLIF(trim(r.merchant_name), ''), NULLIF(trim(r.note), ''), 'রসিদ'),
      CASE WHEN r.warranty_expires_on - 1 = p_day THEN 'দরকার হলে আজই যোগাযোগ করুন। রসিদ ভল্টে আছে।'
           ELSE '৩০ দিন পর ওয়ারেন্টি শেষ হবে। রসিদ ভল্টে আছে।' END, '/receipts'
    FROM public.entry_receipts r
    WHERE r.warranty_expires_on IN (p_day + 1, p_day + 30) AND r.family_id IN (SELECT family_id FROM people)
  ),
  added AS (
    INSERT INTO public.direct_push_queue (user_id, kind, title, body, action_route, dedupe_key)
    SELECT p.user_id, i.kind, i.title, i.body, i.route,
      concat_ws(':', p.user_id, i.kind, i.ref, p_day)
    FROM items i JOIN people p ON p.family_id = i.family_id
    ON CONFLICT (dedupe_key) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO v_count FROM added;

  IF v_count > 0 THEN
    PERFORM public._send_direct_pushes();
  END IF;
  DELETE FROM public.direct_push_queue WHERE created_at < now() - interval '60 days';
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public._queue_web_date_reminders(date) FROM PUBLIC, anon, authenticated;

-- 9:00 in Dhaka.
SELECT cron.schedule('family-finance-web-date-reminders', '0 3 * * *',
  'SELECT public._queue_web_date_reminders();');
