-- PLAN #34: split one bill between my expense and money lent to a person.
--  * record_split_bill: both parts of a new bill, together or not at all
--  * convert_expense_to_due: optional p_lent_paisa, the rest stays an expense
--  * _message_duplicate: also sees a bill that was saved in two parts
-- PLAN #37: comments on a transaction.
--  * entry_comments, add/delete, notification to the other members
--  * comments (and receipts) follow an entry when it is edited
--  * locate_entry: the entry a notification points to, after later edits

CREATE OR REPLACE FUNCTION public.record_split_bill(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_due_client_tx_id uuid,
  p_contact_id uuid,
  p_account_id uuid,
  p_category_id uuid,
  p_total_paisa bigint,
  p_lent_paisa bigint,
  p_entry_date date,
  p_description text DEFAULT '',
  p_due_date date DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_expense uuid;
  v_due uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_client_tx_id IS NULL OR p_due_client_tx_id IS NULL OR p_client_tx_id = p_due_client_tx_id THEN
    RAISE EXCEPTION 'INVALID_INPUT: two different client_tx_ids are required';
  END IF;
  IF p_total_paisa IS NULL OR p_lent_paisa IS NULL OR p_lent_paisa <= 0 OR p_lent_paisa >= p_total_paisa THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: The lent part must be more than 0 and less than the bill';
  END IF;

  v_expense := public.post_transaction(
    p_family_id => p_family_id,
    p_client_tx_id => p_client_tx_id,
    p_entry_date => p_entry_date,
    p_tx_kind => 'EXPENSE',
    p_amount_paisa => p_total_paisa - p_lent_paisa,
    p_from_account_id => p_account_id,
    p_to_account_id => p_category_id,
    p_description => p_description,
    p_attributed_member_id => p_attributed_member_id
  );
  v_due := public.record_personal_due(
    p_family_id, p_due_client_tx_id, p_contact_id, 'LEND', p_lent_paisa, p_account_id,
    p_entry_date, p_description, p_due_date, p_attributed_member_id
  );
  RETURN jsonb_build_object('expense_entry_id', v_expense, 'due_entry_id', v_due);
END;
$$;

DROP FUNCTION IF EXISTS public.convert_expense_to_due(uuid, uuid, uuid);
CREATE OR REPLACE FUNCTION public.convert_expense_to_due(
  p_entry_id uuid,
  p_client_tx_id uuid,
  p_contact_id uuid,
  p_lent_paisa bigint DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_entry public.journal_entries;
  v_caller public.family_members;
  v_amount bigint;
  v_lent bigint;
  v_account uuid;
  v_category uuid;
  v_new_id uuid;
  v_rest_id uuid;
  v_main_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_entry_id IS NULL OR p_client_tx_id IS NULL OR p_contact_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry, client_tx_id and person are required';
  END IF;

  SELECT * INTO v_entry FROM public.journal_entries WHERE id = p_entry_id FOR UPDATE;
  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;
  v_caller := public.current_active_member(v_entry.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- A retry after a lost reply returns the loan already made.
  SELECT je.id INTO v_new_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_entry.family_id
    AND je.client_tx_id = p_client_tx_id
    AND je.replaces_entry_id = p_entry_id;
  IF v_new_id IS NOT NULL THEN
    RETURN v_new_id;
  END IF;

  IF v_entry.tx_kind <> 'EXPENSE' OR v_entry.transfer_subtype IS NOT NULL THEN
    RAISE EXCEPTION 'NOT_CONVERTIBLE: Only a plain expense can become a loan';
  END IF;

  -- Exactly one category line and one paying account.
  SELECT max(jl.credit_paisa),
    (array_agg(jl.account_id) FILTER (WHERE jl.credit_paisa > 0))[1],
    (array_agg(jl.account_id) FILTER (WHERE jl.debit_paisa > 0))[1]
  INTO v_amount, v_account, v_category
  FROM public.journal_lines AS jl
  WHERE jl.journal_entry_id = p_entry_id
  HAVING count(*) = 2 AND count(*) FILTER (WHERE jl.credit_paisa > 0) = 1;
  IF v_account IS NULL
     OR EXISTS (SELECT 1 FROM public.credit_card_emis WHERE source_entry_id = p_entry_id)
     OR EXISTS (SELECT 1 FROM public.investment_payments WHERE journal_entry_id = p_entry_id)
     OR EXISTS (SELECT 1 FROM public.dream_goal_contributions WHERE journal_entry_id = p_entry_id) THEN
    RAISE EXCEPTION 'NOT_CONVERTIBLE: This expense has several parts or is linked to something else';
  END IF;

  v_lent := COALESCE(p_lent_paisa, v_amount);
  IF v_lent <= 0 OR v_lent > v_amount THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: The lent part must be more than 0 and at most the expense';
  END IF;

  -- Checks the month lock, ownership and the 24-hour rule.
  IF v_lent = v_amount THEN
    PERFORM public.void_or_replace_transaction(p_entry_id, NULL, NULL);
  ELSE
    v_rest_id := public.void_or_replace_transaction(p_entry_id, gen_random_uuid(), jsonb_build_object(
      'amount_paisa', v_amount - v_lent,
      'from_account_id', v_account,
      'to_account_id', v_category,
      'description', v_entry.description,
      'attributed_member_id', v_entry.attributed_member_id
    ));
    UPDATE public.journal_entries
    SET project_id = v_entry.project_id, project_task_id = v_entry.project_task_id
    WHERE id = v_rest_id AND v_entry.project_id IS NOT NULL;
  END IF;

  v_new_id := public.record_personal_due(
    v_entry.family_id, p_client_tx_id, p_contact_id, 'LEND', v_lent, v_account,
    v_entry.entry_date, v_entry.description, NULL, v_entry.attributed_member_id
  );
  UPDATE public.journal_entries
  SET replaces_entry_id = p_entry_id, created_at = v_entry.created_at
  WHERE id = v_new_id;

  -- Whatever pointed at the expense follows the part that is still one.
  v_main_id := COALESCE(v_rest_id, v_new_id);
  UPDATE public.entry_receipts SET entry_id = v_main_id WHERE entry_id = p_entry_id;
  UPDATE public.pending_sms_entries SET journal_entry_id = v_main_id WHERE journal_entry_id = p_entry_id;
  UPDATE public.shopping_lists SET posted_journal_entry_id = v_main_id WHERE posted_journal_entry_id = p_entry_id;
  UPDATE public.recurring_bills SET last_paid_entry_id = v_main_id WHERE last_paid_entry_id = p_entry_id;

  RETURN v_new_id;
END;
$$;

CREATE OR REPLACE FUNCTION public._message_duplicate(
  p_family_id uuid,
  p_tx_kind text,
  p_amount_paisa bigint,
  p_entry_date date,
  p_exclude_message_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT d.j
  FROM (
    SELECT 1 AS rank, je.created_at AS at, jsonb_build_object(
      'kind', 'ENTRY', 'id', je.id, 'entry_date', je.entry_date, 'description', je.description
    ) AS j
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind IN ('EXPENSE', 'INCOME', 'TRANSFER')
      AND (je.tx_kind = 'TRANSFER' OR p_tx_kind = 'TRANSFER' OR je.tx_kind::text = p_tx_kind)
      AND je.entry_date BETWEEN p_entry_date - 1 AND p_entry_date + 1
      AND (
        EXISTS (
          SELECT 1 FROM public.journal_lines AS jl
          WHERE jl.journal_entry_id = je.id
            AND p_amount_paisa IN (jl.debit_paisa, jl.credit_paisa)
        )
        -- A bill split with someone: an expense and a loan saved in the same
        -- moment from the same account, which add up to the bill.
        OR (
          je.tx_kind = 'EXPENSE' AND p_tx_kind = 'EXPENSE'
          AND EXISTS (
            SELECT 1
            FROM public.journal_lines AS mine
            JOIN public.journal_entries AS lent
              ON lent.family_id = je.family_id AND lent.status = 'POSTED'
             AND lent.transfer_subtype = 'PERSONAL_DUE'
             AND lent.entry_date = je.entry_date AND lent.created_at = je.created_at
            JOIN public.journal_lines AS theirs
              ON theirs.journal_entry_id = lent.id AND theirs.account_id = mine.account_id
            WHERE mine.journal_entry_id = je.id
              AND mine.credit_paisa > 0 AND theirs.credit_paisa > 0
              AND mine.credit_paisa + theirs.credit_paisa = p_amount_paisa
          )
        )
      )
    UNION ALL
    SELECT 2, p.created_at, jsonb_build_object(
      'kind', 'MESSAGE', 'id', p.id, 'entry_date', p.entry_date, 'description', p.description
    )
    FROM public.pending_sms_entries AS p
    WHERE p.family_id = p_family_id
      AND p.status = 'PENDING'
      AND p.id IS DISTINCT FROM p_exclude_message_id
      AND p.amount_paisa = p_amount_paisa
      AND (p.tx_kind = 'TRANSFER' OR p_tx_kind = 'TRANSFER' OR p.tx_kind = p_tx_kind)
      AND p.entry_date BETWEEN p_entry_date - 1 AND p_entry_date + 1
  ) AS d
  WHERE p_amount_paisa > 0
  ORDER BY d.rank, d.at DESC
  LIMIT 1;
$$;

-- ---------------------------------------------------------------- comments

CREATE TABLE IF NOT EXISTS public.entry_comments (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id        uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  entry_id         uuid NOT NULL REFERENCES public.journal_entries(id) ON DELETE CASCADE,
  author_member_id uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  body             text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 500),
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS entry_comments_entry_idx ON public.entry_comments (entry_id, created_at);
CREATE INDEX IF NOT EXISTS entry_comments_family_idx ON public.entry_comments (family_id);
CREATE INDEX IF NOT EXISTS entry_comments_author_idx ON public.entry_comments (author_member_id);
ALTER TABLE public.entry_comments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.entry_comments FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.entry_comments TO authenticated;
DROP POLICY IF EXISTS entry_comments_select ON public.entry_comments;
CREATE POLICY entry_comments_select ON public.entry_comments
  FOR SELECT TO authenticated
  USING ((public.current_active_member(family_id)).id IS NOT NULL);

-- An edit voids the entry and posts a new one: take these along.
CREATE OR REPLACE FUNCTION public._move_entry_attachments()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  UPDATE public.entry_comments SET entry_id = NEW.id WHERE entry_id = NEW.replaces_entry_id;
  UPDATE public.entry_receipts SET entry_id = NEW.id WHERE entry_id = NEW.replaces_entry_id;
  RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_move_entry_attachments ON public.journal_entries;
CREATE TRIGGER trg_move_entry_attachments
  AFTER INSERT OR UPDATE OF replaces_entry_id ON public.journal_entries
  FOR EACH ROW WHEN (NEW.replaces_entry_id IS NOT NULL)
  EXECUTE FUNCTION public._move_entry_attachments();

-- The entry as it is now, following edits. NULL when it was removed.
CREATE OR REPLACE FUNCTION public.locate_entry(p_entry_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_family uuid;
BEGIN
  SELECT family_id INTO v_family FROM public.journal_entries WHERE id = p_entry_id;
  IF v_family IS NULL OR (public.current_active_member(v_family)).id IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN (
    WITH RECURSIVE chain AS (
      SELECT je.id, 0 AS depth FROM public.journal_entries AS je WHERE je.id = p_entry_id
      UNION ALL
      SELECT je.id, c.depth + 1
      FROM public.journal_entries AS je JOIN chain AS c ON je.replaces_entry_id = c.id
      WHERE c.depth < 50
    )
    SELECT jsonb_build_object('id', je.id, 'entry_date', je.entry_date)
    FROM chain AS c JOIN public.journal_entries AS je ON je.id = c.id
    WHERE je.status = 'POSTED'
    -- Of a split bill, the part that kept the comments.
    ORDER BY EXISTS (SELECT 1 FROM public.entry_comments AS ec WHERE ec.entry_id = je.id) DESC,
      c.depth DESC, (je.tx_kind = 'EXPENSE') DESC
    LIMIT 1
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.add_entry_comment(
  p_comment_id uuid,
  p_entry_id uuid,
  p_body text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_entry public.journal_entries;
  v_caller public.family_members;
  v_body text := btrim(COALESCE(p_body, ''), E' \t\r\n');
  v_about text;
  v_amount bigint;
  v_to uuid;
  v_notif_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_comment_id IS NULL OR p_entry_id IS NULL OR char_length(v_body) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'INVALID_INPUT: A comment of 1 to 500 characters is required';
  END IF;
  SELECT * INTO v_entry FROM public.journal_entries WHERE id = p_entry_id;
  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;
  v_caller := public.current_active_member(v_entry.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF v_entry.status <> 'POSTED' THEN
    RAISE EXCEPTION 'ENTRY_CHANGED: This entry was edited or removed';
  END IF;

  INSERT INTO public.entry_comments (id, family_id, entry_id, author_member_id, body)
  VALUES (p_comment_id, v_entry.family_id, v_entry.id, v_caller.id, v_body)
  ON CONFLICT (id) DO NOTHING;
  IF NOT FOUND THEN
    RETURN p_comment_id; -- a retry: already saved and announced
  END IF;

  -- A failed notification must not lose the comment.
  BEGIN
    SELECT max(jl.credit_paisa) INTO v_amount FROM public.journal_lines AS jl WHERE jl.journal_entry_id = v_entry.id;
    v_about := COALESCE(NULLIF(btrim(v_entry.description), ''), (
      SELECT a.name FROM public.journal_lines AS jl JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE jl.journal_entry_id = v_entry.id
      ORDER BY (a.account_type IN ('EXPENSE', 'INCOME')) DESC LIMIT 1
    ));
    FOR v_to IN
      SELECT fm.user_id FROM public.family_members AS fm
      WHERE fm.family_id = v_entry.family_id AND fm.is_active
        AND fm.user_id IS NOT NULL AND fm.user_id <> v_caller.user_id
    LOOP
      INSERT INTO public.app_notifications (title, body, category, target_type, target_id, action_route, created_by)
      VALUES (
        v_caller.display_name || ' একটি লেনদেনে মন্তব্য করেছেন',
        left(v_body, 160) || E'\n' || public._bn_taka(v_amount) || ' · ' || left(v_about, 60),
        'FAMILY_ACTIVITY', 'USER', v_to, '/entry/' || v_entry.id, NULL
      )
      RETURNING id INTO v_notif_id;
      PERFORM net.http_post(
        url := 'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/budget-alert-push',
        body := jsonb_build_object('notification_id', v_notif_id),
        headers := jsonb_build_object('Content-Type', 'application/json'));
    END LOOP;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'comment notification skipped: %', SQLERRM;
  END;
  RETURN p_comment_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_entry_comment(p_comment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_row public.entry_comments;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT * INTO v_row FROM public.entry_comments WHERE id = p_comment_id;
  IF v_row.id IS NULL THEN
    RETURN;
  END IF;
  IF (public.current_active_member(v_row.family_id)).id IS DISTINCT FROM v_row.author_member_id THEN
    RAISE EXCEPTION 'FORBIDDEN_OTHER_MEMBER_COMMENT: Only your own comments can be deleted';
  END IF;
  DELETE FROM public.entry_comments WHERE id = p_comment_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_split_bill(uuid, uuid, uuid, uuid, uuid, uuid, bigint, bigint, date, text, date, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.convert_expense_to_due(uuid, uuid, uuid, bigint) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public._message_duplicate(uuid, text, bigint, date, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._move_entry_attachments() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.locate_entry(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_entry_comment(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.delete_entry_comment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_split_bill(uuid, uuid, uuid, uuid, uuid, uuid, bigint, bigint, date, text, date, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.convert_expense_to_due(uuid, uuid, uuid, bigint) TO authenticated;
GRANT EXECUTE ON FUNCTION public._message_duplicate(uuid, text, bigint, date, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.locate_entry(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_entry_comment(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_entry_comment(uuid) TO authenticated;
