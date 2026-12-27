-- PLAN #40: complete backups, nightly copies and restore.
--  * family_backups: copies kept on the server (nightly, before a restore,
--    before "delete all data")
--  * get_family_backup_file: the same copy as a signed file for the head
--  * preview_family_restore / restore_family_backup: exact, all or nothing
--  * reset_family_financial_data and delete_family failed once a family had
--    recurring bills or dues people; fixed here

CREATE TABLE IF NOT EXISTS public.family_backups (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id  uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  kind       text NOT NULL CHECK (kind IN ('NIGHTLY', 'BEFORE_RESTORE', 'BEFORE_RESET')),
  payload    text NOT NULL,
  checksum   text NOT NULL,
  counts     jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS family_backups_family_idx ON public.family_backups (family_id, created_at DESC);
ALTER TABLE public.family_backups ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.family_backups FROM PUBLIC, anon, authenticated;

-- Signs backup files, so only files made here are accepted back.
CREATE TABLE IF NOT EXISTS public.app_backup_secret (
  id     boolean PRIMARY KEY DEFAULT true CHECK (id),
  secret text NOT NULL
);
ALTER TABLE public.app_backup_secret ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_backup_secret FROM PUBLIC, anon, authenticated;
INSERT INTO public.app_backup_secret (secret)
VALUES (encode(extensions.gen_random_bytes(32), 'hex')) ON CONFLICT DO NOTHING;

-- Every table of a family, parents before children.
CREATE OR REPLACE FUNCTION public._backup_tables()
RETURNS TABLE (ord integer, tbl text, pk text[], scope text)
LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  VALUES
    (1, 'accounts', ARRAY['id'], 'family'),
    (2, 'projects', ARRAY['id'], 'family'),
    (3, 'project_tasks', ARRAY['id'], 'family'),
    (4, 'journal_entries', ARRAY['id'], 'family'),
    (5, 'journal_lines', ARRAY['id'], 'lines'),
    (6, 'monthly_budgets', ARRAY['id'], 'family'),
    (7, 'monthly_locks', ARRAY['family_id', 'year_month'], 'family'),
    (8, 'credit_cards', ARRAY['id'], 'family'),
    (9, 'credit_card_emis', ARRAY['id'], 'family'),
    (10, 'loans', ARRAY['id'], 'family'),
    (11, 'investments', ARRAY['id'], 'family'),
    (12, 'investment_payments', ARRAY['id'], 'family'),
    (13, 'land_properties', ARRAY['id'], 'family'),
    (14, 'precious_metals', ARRAY['id'], 'family'),
    (15, 'dream_goals', ARRAY['id'], 'family'),
    (16, 'dream_goal_contributions', ARRAY['id'], 'family'),
    (17, 'personal_contacts', ARRAY['id'], 'family'),
    (18, 'recurring_bills', ARRAY['id'], 'family'),
    (19, 'shopping_lists', ARRAY['id'], 'family'),
    (20, 'shopping_list_items', ARRAY['id'], 'family'),
    (21, 'pending_sms_entries', ARRAY['id'], 'family'),
    (22, 'entry_receipts', ARRAY['id'], 'family'),
    (23, 'entry_comments', ARRAY['id'], 'family'),
    (24, 'family_outlook_settings', ARRAY['family_id'], 'family'),
    (25, 'member_monthly_limits', ARRAY['member_id'], 'member'),
    (26, 'budget_alert_log', ARRAY['family_id', 'year_month', 'account_id', 'threshold'], 'family'),
    (27, 'member_limit_alert_log', ARRAY['member_id', 'year_month', 'threshold'], 'member')
$$;

CREATE OR REPLACE FUNCTION public._backup_scope_sql(p_scope text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  SELECT CASE p_scope
    WHEN 'family' THEN 't.family_id = $1'
    WHEN 'lines' THEN 't.journal_entry_id IN (SELECT id FROM public.journal_entries WHERE family_id = $1)'
    WHEN 'member' THEN 't.member_id IN (SELECT id FROM public.family_members WHERE family_id = $1)'
  END
$$;

CREATE OR REPLACE FUNCTION public._family_backup_data(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public'
SET timezone TO 'UTC'
AS $$
DECLARE
  v_t record;
  v_rows jsonb;
  v_out jsonb := '{}'::jsonb;
BEGIN
  SELECT jsonb_build_object('family', to_jsonb(f) - 'id' - 'created_by' - 'created_at') INTO v_out
  FROM public.families AS f WHERE f.id = p_family_id;
  FOR v_t IN SELECT * FROM public._backup_tables() ORDER BY ord LOOP
    -- The inbox notification an alert came from is not part of the backup.
    EXECUTE format(
      'SELECT COALESCE(jsonb_agg(to_jsonb(t) - ''notification_id'' ORDER BY %s), ''[]''::jsonb) FROM public.%I AS t WHERE %s',
      (SELECT string_agg(format('t.%I', c), ', ') FROM unnest(v_t.pk) AS c),
      v_t.tbl, public._backup_scope_sql(v_t.scope)
    ) INTO v_rows USING p_family_id;
    v_out := v_out || jsonb_build_object(v_t.tbl, v_rows);
  END LOOP;
  RETURN v_out;
END;
$$;

CREATE OR REPLACE FUNCTION public._backup_counts(p_data jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  SELECT jsonb_build_object(
    'entries', (SELECT count(*) FROM jsonb_array_elements(p_data->'journal_entries') AS e WHERE e->>'status' = 'POSTED'),
    'accounts', (SELECT count(*) FROM jsonb_array_elements(p_data->'accounts') AS a
                 WHERE a->>'account_type' IN ('ASSET', 'LIABILITY') AND NOT (a->>'is_archived')::boolean)
  )
$$;

CREATE OR REPLACE FUNCTION public._make_family_backup(p_family_id uuid, p_kind text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_data jsonb := public._family_backup_data(p_family_id);
  v_text text := v_data::text;
  v_id uuid;
BEGIN
  INSERT INTO public.family_backups (family_id, kind, payload, checksum, counts)
  VALUES (p_family_id, p_kind, v_text, md5(v_text), public._backup_counts(v_data))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

-- Every night: a copy of each family that changed, then tidy up.
CREATE OR REPLACE FUNCTION public._nightly_family_backups()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_family uuid;
  v_count integer := 0;
BEGIN
  FOR v_family IN SELECT id FROM public.families LOOP
    BEGIN
      IF md5(public._family_backup_data(v_family)::text) IS DISTINCT FROM (
        SELECT checksum FROM public.family_backups
        WHERE family_id = v_family AND kind = 'NIGHTLY' ORDER BY created_at DESC LIMIT 1
      ) THEN
        PERFORM public._make_family_backup(v_family, 'NIGHTLY');
        v_count := v_count + 1;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'nightly backup failed for one family: %', SQLERRM;
    END;
  END LOOP;

  DELETE FROM public.family_backups
  WHERE kind <> 'NIGHTLY' AND created_at < now() - interval '30 days';
  -- The newest seven, and the newest of each of the last four weeks.
  DELETE FROM public.family_backups AS b
  USING (
    SELECT id,
      row_number() OVER (PARTITION BY family_id ORDER BY created_at DESC) AS n,
      row_number() OVER (PARTITION BY family_id, date_trunc('week', created_at) ORDER BY created_at DESC) AS in_week,
      dense_rank() OVER (PARTITION BY family_id ORDER BY date_trunc('week', created_at) DESC) AS week
    FROM public.family_backups WHERE kind = 'NIGHTLY'
  ) AS k
  WHERE b.id = k.id AND k.n > 7 AND NOT (k.in_week = 1 AND k.week <= 4);
  RETURN v_count;
END;
$$;

CREATE OR REPLACE FUNCTION public._backup_signature(p_family_id uuid, p_created_at text, p_payload text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
  SELECT encode(hmac(p_family_id::text || '|' || p_created_at || '|' || md5(p_payload), secret, 'sha256'), 'hex')
  FROM public.app_backup_secret
$$;

CREATE OR REPLACE FUNCTION public._assert_backup_head(p_family_id uuid)
RETURNS public.family_members
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only the family head can use backups';
  END IF;
  RETURN v_caller;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_family_backups(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public._assert_backup_head(p_family_id);
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', id, 'kind', kind, 'created_at', created_at, 'counts', counts
    ) ORDER BY created_at DESC)
    FROM public.family_backups WHERE family_id = p_family_id
  ), '[]'::jsonb);
END;
$$;

-- The payload is text inside the file, so no program that rewrites the JSON
-- can change a number or a date on the way.
CREATE OR REPLACE FUNCTION public.get_family_backup_file(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_data jsonb;
  v_payload text;
  v_at text := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
BEGIN
  PERFORM public._assert_backup_head(p_family_id);
  v_data := public._family_backup_data(p_family_id);
  v_payload := v_data::text;
  RETURN jsonb_build_object(
    'format', 'family-finance-backup',
    'version', 2,
    'family_id', p_family_id,
    'family_name', v_data->'family'->>'name',
    'created_at', v_at,
    'counts', public._backup_counts(v_data),
    'signature', public._backup_signature(p_family_id, v_at, v_payload),
    'payload', v_payload
  );
END;
$$;

-- A stored copy or an uploaded file, checked. Head only.
CREATE OR REPLACE FUNCTION public._load_family_backup(
  p_family_id uuid, p_backup_id uuid, p_file jsonb,
  OUT data jsonb, OUT created_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public._assert_backup_head(p_family_id);
  IF p_backup_id IS NOT NULL THEN
    SELECT b.payload::jsonb, b.created_at INTO data, created_at
    FROM public.family_backups AS b
    WHERE b.id = p_backup_id AND b.family_id = p_family_id AND b.checksum = md5(b.payload);
    IF data IS NULL THEN
      RAISE EXCEPTION 'BACKUP_NOT_FOUND: This copy no longer exists';
    END IF;
    RETURN;
  END IF;

  IF p_file IS NULL OR jsonb_typeof(p_file) <> 'object'
     OR p_file->>'format' IS DISTINCT FROM 'family-finance-backup' THEN
    RAISE EXCEPTION 'BACKUP_NOT_A_BACKUP: Not a backup file of this app';
  END IF;
  IF p_file->>'version' = '1' THEN
    RAISE EXCEPTION 'BACKUP_OLD_FORMAT: Files from older versions cannot be restored';
  END IF;
  IF p_file->>'version' IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'BACKUP_TOO_NEW: Update the app to use this file';
  END IF;
  IF p_file->>'family_id' IS DISTINCT FROM p_family_id::text THEN
    RAISE EXCEPTION 'BACKUP_OTHER_FAMILY: This file belongs to another family';
  END IF;
  IF p_file->>'payload' IS NULL OR p_file->>'signature' IS DISTINCT FROM
     public._backup_signature(p_family_id, p_file->>'created_at', p_file->>'payload') THEN
    RAISE EXCEPTION 'BACKUP_DAMAGED: The file was changed or is incomplete';
  END IF;
  data := (p_file->>'payload')::jsonb;
  created_at := (p_file->>'created_at')::timestamptz;
END;
$$;

CREATE OR REPLACE FUNCTION public._backup_entry_list(p_from jsonb, p_without jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  WITH gone AS (
    SELECT e FROM jsonb_array_elements(p_from->'journal_entries') AS e
    WHERE e->>'status' = 'POSTED' AND NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_without->'journal_entries') AS o
      WHERE o->>'id' = e->>'id' AND o->>'status' = 'POSTED'
    )
  ),
  shown AS (
    SELECT e FROM gone ORDER BY e->>'entry_date' DESC, e->>'created_at' DESC LIMIT 100
  )
  SELECT jsonb_build_object(
    'count', (SELECT count(*) FROM gone),
    'items', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'entry_date', e->>'entry_date', 'tx_kind', e->>'tx_kind',
        'title', COALESCE(NULLIF(btrim(e->>'description'), ''), (
          SELECT a->>'name' FROM jsonb_array_elements(p_from->'journal_lines') AS l
          JOIN jsonb_array_elements(p_from->'accounts') AS a ON a->>'id' = l->>'account_id'
          WHERE l->>'journal_entry_id' = e->>'id'
          ORDER BY (a->>'account_type' IN ('EXPENSE', 'INCOME')) DESC LIMIT 1
        ), ''),
        'amount_paisa', (
          SELECT max((l->>'credit_paisa')::bigint) FROM jsonb_array_elements(p_from->'journal_lines') AS l
          WHERE l->>'journal_entry_id' = e->>'id'
        )
      ) ORDER BY e->>'entry_date' DESC, e->>'created_at' DESC) FROM shown
    ), '[]'::jsonb)
  )
$$;

CREATE OR REPLACE FUNCTION public._backup_balances(p_data jsonb)
RETURNS TABLE (account_id text, name text, balance bigint)
LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  SELECT a->>'id', a->>'name',
    COALESCE(sum((l->>'debit_paisa')::bigint - (l->>'credit_paisa')::bigint) FILTER (WHERE e IS NOT NULL), 0)::bigint
      * CASE WHEN a->>'account_type' = 'ASSET' THEN 1 ELSE -1 END
  FROM jsonb_array_elements(p_data->'accounts') AS a
  LEFT JOIN jsonb_array_elements(p_data->'journal_lines') AS l ON l->>'account_id' = a->>'id'
  LEFT JOIN jsonb_array_elements(p_data->'journal_entries') AS e
    ON e->>'id' = l->>'journal_entry_id' AND e->>'status' = 'POSTED'
  WHERE a->>'account_type' IN ('ASSET', 'LIABILITY')
  GROUP BY a
$$;

-- What a restore would change. Changes nothing.
CREATE OR REPLACE FUNCTION public.preview_family_restore(
  p_family_id uuid, p_backup_id uuid DEFAULT NULL, p_file jsonb DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_then jsonb;
  v_at timestamptz;
  v_now jsonb;
BEGIN
  SELECT l.data, l.created_at INTO v_then, v_at
  FROM public._load_family_backup(p_family_id, p_backup_id, p_file) AS l;
  v_now := public._family_backup_data(p_family_id);
  RETURN jsonb_build_object(
    'created_at', v_at,
    'counts', public._backup_counts(v_then),
    'same', v_then = v_now,
    'coming_back', public._backup_entry_list(v_then, v_now),
    'going_away', public._backup_entry_list(v_now, v_then),
    'balances', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'name', COALESCE(n.name, t.name), 'now_paisa', COALESCE(n.balance, 0), 'then_paisa', COALESCE(t.balance, 0)
      ) ORDER BY abs(COALESCE(n.balance, 0) - COALESCE(t.balance, 0)) DESC)
      FROM public._backup_balances(v_now) AS n
      FULL JOIN public._backup_balances(v_then) AS t USING (account_id)
      WHERE COALESCE(n.balance, 0) <> COALESCE(t.balance, 0)
    ), '[]'::jsonb),
    'other_changed', COALESCE((
      SELECT jsonb_agg(b.tbl ORDER BY b.ord) FROM public._backup_tables() AS b
      WHERE b.tbl NOT IN ('journal_entries', 'journal_lines', 'budget_alert_log', 'member_limit_alert_log')
        AND v_then->b.tbl IS DISTINCT FROM v_now->b.tbl
    ), '[]'::jsonb)
  );
END;
$$;

-- Makes the family's data exactly what it was in the copy. Returns the id of
-- the copy made just before, which undoes this.
CREATE OR REPLACE FUNCTION public.restore_family_backup(
  p_family_id uuid, p_backup_id uuid DEFAULT NULL, p_file jsonb DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'extensions'
SET timezone TO 'UTC'
AS $$
DECLARE
  v_caller public.family_members;
  v_data jsonb;
  v_at timestamptz;
  v_undo uuid;
  v_t record;
  v_rows jsonb;
  v_cols text;
  v_bad bigint;
  v_to uuid;
  v_notif uuid;
BEGIN
  v_caller := public._assert_backup_head(p_family_id);
  PERFORM 1 FROM public.families WHERE id = p_family_id FOR UPDATE;
  SELECT l.data, l.created_at INTO v_data, v_at
  FROM public._load_family_backup(p_family_id, p_backup_id, p_file) AS l;
  v_undo := public._make_family_backup(p_family_id, 'BEFORE_RESTORE');

  PERFORM set_config('app.restoring', '1', true); -- silences the alert triggers
  SET CONSTRAINTS ALL DEFERRED;
  FOR v_t IN SELECT * FROM public._backup_tables() ORDER BY ord DESC LOOP
    EXECUTE format('DELETE FROM public.%I AS t WHERE %s', v_t.tbl, public._backup_scope_sql(v_t.scope))
    USING p_family_id;
  END LOOP;

  UPDATE public.families AS f SET
    name = r.name, currency_code = r.currency_code, currency_symbol = r.currency_symbol,
    budget_alerts_enabled = r.budget_alerts_enabled, monthly_summary_enabled = r.monthly_summary_enabled
  FROM jsonb_populate_record(NULL::public.families, v_data->'family') AS r
  WHERE f.id = p_family_id;

  FOR v_t IN SELECT * FROM public._backup_tables() ORDER BY ord LOOP
    v_rows := COALESCE(v_data->v_t.tbl, '[]'::jsonb);
    CONTINUE WHEN jsonb_array_length(v_rows) = 0;
    -- Only the columns the copy has; newer ones keep their defaults.
    SELECT string_agg(quote_ident(k.key), ', '),
      count(*) FILTER (WHERE NOT EXISTS (
        SELECT 1 FROM pg_attribute AS a
        WHERE a.attrelid = ('public.' || quote_ident(v_t.tbl))::regclass
          AND a.attname = k.key AND a.attnum > 0 AND NOT a.attisdropped))
    INTO v_cols, v_bad
    FROM jsonb_object_keys(v_rows->0) AS k(key);
    IF v_bad > 0 THEN
      RAISE EXCEPTION 'BACKUP_INCOMPATIBLE: % has changed too much since this copy', v_t.tbl;
    END IF;
    EXECUTE format(
      'INSERT INTO public.%1$I (%2$s) SELECT %2$s FROM jsonb_populate_recordset(NULL::public.%1$I, $1)',
      v_t.tbl, v_cols
    ) USING v_rows;
  END LOOP;

  SET CONSTRAINTS ALL IMMEDIATE; -- every entry must balance
  SET CONSTRAINTS ALL DEFERRED;

  -- Row by row, the data must now be what the copy says, no more, no less.
  FOR v_t IN SELECT * FROM public._backup_tables() ORDER BY ord LOOP
    v_rows := COALESCE(v_data->v_t.tbl, '[]'::jsonb);
    EXECUTE format(
      'SELECT abs(jsonb_array_length($2) - (SELECT count(*) FROM public.%1$I AS t WHERE %2$s))
         + (SELECT count(*) FROM jsonb_array_elements($2) AS p
            WHERE NOT EXISTS (SELECT 1 FROM public.%1$I AS t WHERE %3$s AND to_jsonb(t) @> p))',
      v_t.tbl, public._backup_scope_sql(v_t.scope),
      (SELECT string_agg(format('t.%1$I::text = p->>%1$L', c), ' AND ') FROM unnest(v_t.pk) AS c)
    ) INTO v_bad USING p_family_id, v_rows;
    IF v_bad <> 0 THEN
      RAISE EXCEPTION 'RESTORE_MISMATCH: % rows of % did not come back right', v_bad, v_t.tbl;
    END IF;
  END LOOP;
  PERFORM set_config('app.restoring', '', true);

  BEGIN
    FOR v_to IN
      SELECT fm.user_id FROM public.family_members AS fm
      WHERE fm.family_id = p_family_id AND fm.is_active AND fm.user_id IS NOT NULL AND fm.user_id <> v_caller.user_id
    LOOP
      INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
      VALUES (
        'হিসাব আগের অবস্থায় ফেরানো হয়েছে',
        v_caller.display_name || ' পরিবারের হিসাব '
          || translate(to_char(v_at AT TIME ZONE 'Asia/Dhaka', 'DD/MM/YYYY'), '0123456789', '০১২৩৪৫৬৭৮৯')
          || ' তারিখের অবস্থায় ফিরিয়েছেন। এর পরে লেখা এন্ট্রি আর নেই।',
        'FAMILY_ACTIVITY', 'USER', v_to, '/home', NULL
      ) RETURNING id INTO v_notif;
      PERFORM net.http_post(
        url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
        body := jsonb_build_object('notification_id', v_notif),
        headers := jsonb_build_object('Content-Type', 'application/json'));
    END LOOP;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'restore notification skipped: %', SQLERRM;
  END;
  RETURN v_undo;
END;
$$;

-- These three stay quiet while a restore writes its rows.
DROP TRIGGER IF EXISTS trg_budget_alert_after_line ON public.journal_lines;
CREATE TRIGGER trg_budget_alert_after_line AFTER INSERT ON public.journal_lines
  FOR EACH ROW WHEN (NEW.debit_paisa > 0 AND current_setting('app.restoring', true) IS DISTINCT FROM '1')
  EXECUTE FUNCTION public._budget_alert_after_line();
DROP TRIGGER IF EXISTS trg_member_limit_after_line ON public.journal_lines;
CREATE TRIGGER trg_member_limit_after_line AFTER INSERT ON public.journal_lines
  FOR EACH ROW WHEN (NEW.debit_paisa > 0 AND current_setting('app.restoring', true) IS DISTINCT FROM '1')
  EXECUTE FUNCTION public._member_limit_after_line();
DROP TRIGGER IF EXISTS trg_move_entry_attachments ON public.journal_entries;
CREATE TRIGGER trg_move_entry_attachments AFTER INSERT OR UPDATE OF replaces_entry_id ON public.journal_entries
  FOR EACH ROW WHEN (NEW.replaces_entry_id IS NOT NULL AND current_setting('app.restoring', true) IS DISTINCT FROM '1')
  EXECUTE FUNCTION public._move_entry_attachments();

-- "Delete all data": keeps members, categories and settings.
CREATE OR REPLACE FUNCTION public.reset_family_financial_data(p_family_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_caller public.family_members;
  v_t record;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can reset family data';
  END IF;
  PERFORM 1 FROM public.families AS f WHERE f.id = p_family_id FOR UPDATE;
  PERFORM public._make_family_backup(p_family_id, 'BEFORE_RESET');

  FOR v_t IN
    SELECT * FROM public._backup_tables()
    WHERE tbl NOT IN ('accounts', 'family_outlook_settings', 'member_monthly_limits') ORDER BY ord DESC
  LOOP
    EXECUTE format('DELETE FROM public.%I AS t WHERE %s', v_t.tbl, public._backup_scope_sql(v_t.scope))
    USING p_family_id;
  END LOOP;
  UPDATE public.family_outlook_settings SET fund_account_ids = NULL WHERE family_id = p_family_id;
  DELETE FROM public.accounts
  WHERE family_id = p_family_id AND is_system = false AND account_type IN ('ASSET', 'LIABILITY');
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_family(p_family_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_caller public.family_members;
  v_t record;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can delete the family';
  END IF;
  PERFORM 1 FROM public.families AS f WHERE f.id = p_family_id FOR UPDATE;
  FOR v_t IN SELECT * FROM public._backup_tables() ORDER BY ord DESC LOOP
    EXECUTE format('DELETE FROM public.%I AS t WHERE %s', v_t.tbl, public._backup_scope_sql(v_t.scope))
    USING p_family_id;
  END LOOP;
  DELETE FROM public.family_invites WHERE family_id = p_family_id;
  DELETE FROM public.family_members WHERE family_id = p_family_id;
  DELETE FROM public.families WHERE id = p_family_id;
END;
$$;

-- On the 1st: the copies above live on the same server, so ask the head to
-- keep a file somewhere else too.
CREATE OR REPLACE FUNCTION public._remind_backup_file()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_to uuid;
  v_notif uuid;
BEGIN
  FOR v_to IN
    SELECT fm.user_id FROM public.family_members AS fm
    WHERE fm.role = 'HEAD' AND fm.is_active AND fm.user_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM public.journal_entries AS je WHERE je.family_id = fm.family_id)
  LOOP
    INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
    VALUES ('ব্যাকআপ ফাইল রেখে দিন',
      'মাসে একবার হিসাবের একটা ফাইল Drive বা অন্য নিরাপদ জায়গায় রাখুন। ফোন বা সার্ভারে সমস্যা হলে এটাই কাজে লাগবে।',
      'REMINDER', 'USER', v_to, '/backup', NULL)
    RETURNING id INTO v_notif;
    PERFORM net.http_post(
      url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
      body := jsonb_build_object('notification_id', v_notif),
      headers := jsonb_build_object('Content-Type', 'application/json'));
  END LOOP;
END;
$$;

DO $$
DECLARE
  v_f record;
BEGIN
  FOR v_f IN
    SELECT oid::regprocedure AS sig, proname FROM pg_proc
    WHERE pronamespace = 'public'::regnamespace AND proname IN (
      '_backup_tables', '_backup_scope_sql', '_family_backup_data', '_backup_counts', '_make_family_backup',
      '_nightly_family_backups', '_backup_signature', '_assert_backup_head', '_load_family_backup',
      '_backup_entry_list', '_backup_balances', '_remind_backup_file',
      'list_family_backups', 'get_family_backup_file', 'preview_family_restore', 'restore_family_backup')
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', v_f.sig);
    IF v_f.proname NOT LIKE '\_%' THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', v_f.sig);
    END IF;
  END LOOP;
END;
$$;

-- 3:00 at night and the 1st at 10:00, Dhaka time.
SELECT cron.schedule('family-finance-nightly-backups', '0 21 * * *', 'SELECT public._nightly_family_backups();');
SELECT cron.schedule('family-finance-backup-reminder', '0 4 1 * *', 'SELECT public._remind_backup_file();');
