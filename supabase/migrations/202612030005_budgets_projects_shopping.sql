-- Monthly budgets, projects & tasks, and collaborative shopping lists schema + RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql, 202612030002_onboarding_rpcs.sql,
-- 202612030003_ledger_rpcs.sql, and 202612030004_reporting_rpcs.sql (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. New Tables (Monthly Budgets, Projects, Project Tasks, Shopping Lists)
-- ---------------------------------------------------------------------------

CREATE TABLE public.monthly_budgets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  year_month text NOT NULL CHECK (year_month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  account_id uuid NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  budget_paisa bigint NOT NULL CHECK (budget_paisa >= 0),
  updated_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT monthly_budgets_family_month_account_unique UNIQUE (family_id, year_month, account_id)
);

CREATE TABLE public.projects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL,
  description text NOT NULL DEFAULT '',
  budget_paisa bigint NOT NULL DEFAULT 0 CHECK (budget_paisa >= 0),
  target_date date,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'COMPLETED')),
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.project_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  project_id uuid NOT NULL REFERENCES public.projects (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL,
  budget_paisa bigint NOT NULL DEFAULT 0 CHECK (budget_paisa >= 0),
  is_completed boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.shopping_lists (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  title text NOT NULL,
  shopping_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'POSTED')),
  project_id uuid REFERENCES public.projects (id) ON DELETE SET NULL,
  project_task_id uuid REFERENCES public.project_tasks (id) ON DELETE SET NULL,
  posted_journal_entry_id uuid REFERENCES public.journal_entries (id) ON DELETE SET NULL,
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  posted_by_member_id uuid REFERENCES public.family_members (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.shopping_list_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shopping_list_id uuid NOT NULL REFERENCES public.shopping_lists (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  item_name text NOT NULL,
  quantity_label text NOT NULL DEFAULT '',
  expense_account_id uuid NOT NULL REFERENCES public.accounts (id),
  estimated_paisa bigint NOT NULL DEFAULT 0 CHECK (estimated_paisa >= 0),
  actual_paisa bigint NOT NULL DEFAULT 0 CHECK (actual_paisa >= 0),
  is_bought boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 2. Journal Entry Project Tagging & Performance Indexes
-- ---------------------------------------------------------------------------

ALTER TABLE public.journal_entries
  ADD COLUMN IF NOT EXISTS project_id uuid REFERENCES public.projects (id) ON DELETE SET NULL;

ALTER TABLE public.journal_entries
  ADD COLUMN IF NOT EXISTS project_task_id uuid REFERENCES public.project_tasks (id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_journal_entries_project_id
  ON public.journal_entries (project_id);

CREATE INDEX IF NOT EXISTS idx_journal_entries_project_task_id
  ON public.journal_entries (project_task_id);

CREATE INDEX IF NOT EXISTS idx_monthly_budgets_family_year_month
  ON public.monthly_budgets (family_id, year_month);

CREATE INDEX IF NOT EXISTS idx_projects_family_id
  ON public.projects (family_id);

CREATE INDEX IF NOT EXISTS idx_project_tasks_project_id
  ON public.project_tasks (project_id);

CREATE INDEX IF NOT EXISTS idx_shopping_lists_family_created_at
  ON public.shopping_lists (family_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_shopping_list_items_shopping_list_id
  ON public.shopping_list_items (shopping_list_id);

-- ---------------------------------------------------------------------------
-- 3. Row-Level Security (Open Family Read, Zero Direct Client Writes)
-- ---------------------------------------------------------------------------

ALTER TABLE public.monthly_budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.project_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shopping_lists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shopping_list_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY monthly_budgets_select_active_member
  ON public.monthly_budgets
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY projects_select_active_member
  ON public.projects
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY project_tasks_select_active_member
  ON public.project_tasks
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY shopping_lists_select_active_member
  ON public.shopping_lists
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY shopping_list_items_select_active_member
  ON public.shopping_list_items
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

-- ---------------------------------------------------------------------------
-- 4. Internal Helpers (not callable by clients)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._assert_project_task_in_family(
  p_family_id uuid,
  p_project_id uuid,
  p_project_task_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project public.projects;
  v_task    public.project_tasks;
BEGIN
  IF p_project_id IS NULL THEN
    IF p_project_task_id IS NOT NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required when p_project_task_id is provided';
    END IF;
    RETURN;
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id;

  IF v_project.id IS NULL OR v_project.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'PROJECT_NOT_IN_FAMILY: Project does not belong to this family';
  END IF;

  IF p_project_task_id IS NOT NULL THEN
    SELECT *
    INTO v_task
    FROM public.project_tasks AS pt
    WHERE pt.id = p_project_task_id;

    IF v_task.id IS NULL OR v_task.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'TASK_NOT_IN_FAMILY: Project task does not belong to this family';
    END IF;

    IF v_task.project_id IS DISTINCT FROM p_project_id THEN
      RAISE EXCEPTION 'TASK_PROJECT_MISMATCH: Project task does not belong to the specified project';
    END IF;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public._assert_project_task_in_family(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. tag_entry_project (Backwards-compatible Project/Task Tagging)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.tag_entry_project(
  p_entry_id uuid,
  p_project_id uuid,
  p_project_task_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_entry  public.journal_entries;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_entry_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_entry_id is required';
  END IF;

  SELECT *
  INTO v_entry
  FROM public.journal_entries AS je
  WHERE je.id = p_entry_id
  FOR UPDATE;

  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;

  v_caller := public.current_active_member(v_entry.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_entry.status <> 'POSTED' THEN
    RAISE EXCEPTION 'ENTRY_NOT_POSTED: Only POSTED journal entries can be tagged';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_entry.family_id, v_entry.entry_date);
  PERFORM public._assert_project_task_in_family(v_entry.family_id, p_project_id, p_project_task_id);

  UPDATE public.journal_entries
  SET
    project_id = p_project_id,
    project_task_id = p_project_task_id
  WHERE id = p_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.tag_entry_project(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tag_entry_project(uuid, uuid, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. Monthly Budget RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.upsert_monthly_budget(
  p_family_id uuid,
  p_year_month text,
  p_account_id uuid,
  p_budget_paisa bigint
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller    public.family_members;
  v_account   public.accounts;
  v_budget_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_account_id are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage monthly budgets';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL OR v_account.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
  END IF;

  IF v_account.account_type <> 'EXPENSE' OR v_account.subtype <> 'CATEGORY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Monthly budgets can only be set for EXPENSE categories';
  END IF;

  IF p_budget_paisa = 0 THEN
    DELETE FROM public.monthly_budgets
    WHERE family_id = p_family_id
      AND year_month = p_year_month
      AND account_id = p_account_id;

    RETURN NULL;
  END IF;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot set budget on an archived expense category';
  END IF;

  INSERT INTO public.monthly_budgets (
    family_id,
    year_month,
    account_id,
    budget_paisa,
    updated_by_member_id,
    updated_at
  ) VALUES (
    p_family_id,
    p_year_month,
    p_account_id,
    p_budget_paisa,
    v_caller.id,
    now()
  )
  ON CONFLICT (family_id, year_month, account_id) DO UPDATE
  SET
    budget_paisa = EXCLUDED.budget_paisa,
    updated_by_member_id = EXCLUDED.updated_by_member_id,
    updated_at = now()
  RETURNING id INTO v_budget_id;

  RETURN v_budget_id;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_monthly_budget(uuid, text, uuid, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_monthly_budget(uuid, text, uuid, bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.copy_previous_month_budgets(
  p_family_id uuid,
  p_target_year_month text
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller             public.family_members;
  v_target_month_start date;
  v_prev_year_month    text;
  v_copied_count       int := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can copy monthly budgets';
  END IF;

  IF p_target_year_month IS NULL
    OR length(p_target_year_month) <> 7
    OR p_target_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: target year_month must match YYYY-MM';
  END IF;

  v_target_month_start := to_date(p_target_year_month || '-01', 'YYYY-MM-DD');
  v_prev_year_month := to_char(v_target_month_start - interval '1 month', 'YYYY-MM');

  INSERT INTO public.monthly_budgets (
    family_id,
    year_month,
    account_id,
    budget_paisa,
    updated_by_member_id,
    updated_at
  )
  SELECT
    p_family_id,
    p_target_year_month,
    mb.account_id,
    mb.budget_paisa,
    v_caller.id,
    now()
  FROM public.monthly_budgets AS mb
  JOIN public.accounts AS a
    ON a.id = mb.account_id
  WHERE mb.family_id = p_family_id
    AND mb.year_month = v_prev_year_month
    AND a.family_id = p_family_id
    AND a.account_type = 'EXPENSE'
    AND a.subtype = 'CATEGORY'
    AND a.is_archived = false
  ON CONFLICT (family_id, year_month, account_id) DO NOTHING;

  GET DIAGNOSTICS v_copied_count = ROW_COUNT;
  RETURN v_copied_count;
END;
$$;

REVOKE ALL ON FUNCTION public.copy_previous_month_budgets(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_previous_month_budgets(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_monthly_budgets(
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
  v_caller             public.family_members;
  v_month_start        date;
  v_month_end          date;
  v_total_budget_paisa bigint := 0;
  v_total_spent_paisa  bigint := 0;
  v_categories         jsonb;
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

  v_month_start := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end   := (v_month_start + interval '1 month' - interval '1 day')::date;

  WITH month_spend AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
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
  ),
  category_rows AS (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(mb.budget_paisa, 0)::bigint AS budget_paisa,
      COALESCE(ms.spent_paisa, 0)::bigint AS spent_paisa
    FROM public.accounts AS a
    LEFT JOIN public.monthly_budgets AS mb
      ON mb.family_id = p_family_id
     AND mb.year_month = p_year_month
     AND mb.account_id = a.id
    LEFT JOIN month_spend AS ms
      ON ms.account_id = a.id
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
      AND (a.is_archived = false OR mb.id IS NOT NULL)
  )
  SELECT
    COALESCE(SUM(cr.budget_paisa), 0)::bigint,
    COALESCE(SUM(cr.spent_paisa), 0)::bigint,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'account_id', cr.account_id,
          'name', cr.name,
          'budget_paisa', cr.budget_paisa,
          'spent_paisa', cr.spent_paisa
        )
        ORDER BY cr.budget_paisa DESC, cr.spent_paisa DESC, cr.name ASC
      ),
      '[]'::jsonb
    )
  INTO
    v_total_budget_paisa,
    v_total_spent_paisa,
    v_categories
  FROM category_rows AS cr;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_budget_paisa', v_total_budget_paisa,
    'total_spent_paisa', v_total_spent_paisa,
    'categories', v_categories
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_monthly_budgets(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_monthly_budgets(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. Project & Task RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_project(
  p_family_id uuid,
  p_name text,
  p_description text DEFAULT '',
  p_budget_paisa bigint DEFAULT 0,
  p_target_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_name        text;
  v_description text;
  v_project_id  uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create projects';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Project name must be non-blank';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  INSERT INTO public.projects (
    family_id,
    name,
    description,
    budget_paisa,
    target_date,
    status,
    created_by_member_id
  ) VALUES (
    p_family_id,
    v_name,
    v_description,
    p_budget_paisa,
    p_target_date,
    'ACTIVE',
    v_caller.id
  )
  RETURNING id INTO v_project_id;

  RETURN v_project_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_project(uuid, text, text, bigint, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_project(uuid, text, text, bigint, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.update_project(
  p_project_id uuid,
  p_name text,
  p_description text,
  p_budget_paisa bigint,
  p_target_date date,
  p_status text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project     public.projects;
  v_caller      public.family_members;
  v_name        text;
  v_description text;
  v_status      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_project_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required';
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id
  FOR UPDATE;

  IF v_project.id IS NULL THEN
    RAISE EXCEPTION 'PROJECT_NOT_FOUND: Project not found';
  END IF;

  v_caller := public.current_active_member(v_project.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update projects';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Project name must be non-blank';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  v_status := upper(btrim(p_status, E' \t\r\n'));
  IF v_status IS NULL OR v_status NOT IN ('ACTIVE', 'COMPLETED') THEN
    RAISE EXCEPTION 'INVALID_STATUS: Project status must be ACTIVE or COMPLETED';
  END IF;

  UPDATE public.projects
  SET
    name = v_name,
    description = v_description,
    budget_paisa = p_budget_paisa,
    target_date = p_target_date,
    status = v_status
  WHERE id = p_project_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_project(uuid, text, text, bigint, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project(uuid, text, text, bigint, date, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_project_task(
  p_project_id uuid,
  p_name text,
  p_budget_paisa bigint DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project         public.projects;
  v_caller          public.family_members;
  v_name            text;
  v_next_sort_order int;
  v_task_id         uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_project_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required';
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id
  FOR UPDATE;

  IF v_project.id IS NULL THEN
    RAISE EXCEPTION 'PROJECT_NOT_FOUND: Project not found';
  END IF;

  v_caller := public.current_active_member(v_project.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create project tasks';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Task name must be non-blank';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  SELECT COALESCE(MAX(pt.sort_order), 0) + 1
  INTO v_next_sort_order
  FROM public.project_tasks AS pt
  WHERE pt.project_id = p_project_id;

  INSERT INTO public.project_tasks (
    project_id,
    family_id,
    name,
    budget_paisa,
    sort_order
  ) VALUES (
    p_project_id,
    v_project.family_id,
    v_name,
    p_budget_paisa,
    v_next_sort_order
  )
  RETURNING id INTO v_task_id;

  RETURN v_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_project_task(uuid, text, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_project_task(uuid, text, bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.update_project_task(
  p_task_id uuid,
  p_name text,
  p_budget_paisa bigint,
  p_is_completed boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_task   public.project_tasks;
  v_caller public.family_members;
  v_name   text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_task_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_task_id is required';
  END IF;

  SELECT *
  INTO v_task
  FROM public.project_tasks AS pt
  WHERE pt.id = p_task_id
  FOR UPDATE;

  IF v_task.id IS NULL THEN
    RAISE EXCEPTION 'TASK_NOT_FOUND: Project task not found';
  END IF;

  v_caller := public.current_active_member(v_task.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update project tasks';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Task name must be non-blank';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  IF p_is_completed IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_completed must not be null';
  END IF;

  UPDATE public.project_tasks
  SET
    name = v_name,
    budget_paisa = p_budget_paisa,
    is_completed = p_is_completed
  WHERE id = p_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_project_task(uuid, text, bigint, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project_task(uuid, text, bigint, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_projects_overview(
  p_family_id uuid
)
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

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- Aggregate project spend and task spend independently from posted EXPENSE lines
  -- so joining tasks never multiplies project-level totals.
  WITH project_spend AS (
    SELECT
      je.project_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.project_id IS NOT NULL
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY je.project_id
  ),
  task_spend AS (
    SELECT
      je.project_task_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.project_task_id IS NOT NULL
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY je.project_task_id
  ),
  tasks_by_project AS (
    SELECT
      pt.project_id,
      jsonb_agg(
        jsonb_build_object(
          'id', pt.id,
          'name', pt.name,
          'budget_paisa', pt.budget_paisa,
          'spent_paisa', COALESCE(ts.spent_paisa, 0)::bigint,
          'is_completed', pt.is_completed,
          'sort_order', pt.sort_order
        )
        ORDER BY pt.sort_order ASC, pt.created_at ASC, pt.id ASC
      ) AS tasks
    FROM public.project_tasks AS pt
    LEFT JOIN task_spend AS ts
      ON ts.project_task_id = pt.id
    WHERE pt.family_id = p_family_id
    GROUP BY pt.project_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'description', p.description,
        'budget_paisa', p.budget_paisa,
        'spent_paisa', COALESCE(ps.spent_paisa, 0)::bigint,
        'target_date', to_char(p.target_date, 'YYYY-MM-DD'),
        'status', p.status,
        'created_at', p.created_at,
        'tasks', COALESCE(tbp.tasks, '[]'::jsonb)
      )
      ORDER BY (p.status = 'ACTIVE') DESC, p.created_at DESC, p.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.projects AS p
  LEFT JOIN project_spend AS ps
    ON ps.project_id = p.id
  LEFT JOIN tasks_by_project AS tbp
    ON tbp.project_id = p.id
  WHERE p.family_id = p_family_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_projects_overview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_projects_overview(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 8. Shopping List RPCs (Accessible to All Active Family Members)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_shopping_list(
  p_family_id uuid,
  p_title text,
  p_shopping_date date DEFAULT CURRENT_DATE,
  p_project_id uuid DEFAULT NULL,
  p_project_task_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_title         text;
  v_shopping_date date;
  v_list_id       uuid;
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

  v_title := btrim(p_title, E' \t\r\n');
  IF v_title IS NULL OR v_title = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Shopping list title must be non-blank';
  END IF;

  v_shopping_date := COALESCE(p_shopping_date, CURRENT_DATE);

  PERFORM public._assert_project_task_in_family(p_family_id, p_project_id, p_project_task_id);

  INSERT INTO public.shopping_lists (
    family_id,
    title,
    shopping_date,
    status,
    project_id,
    project_task_id,
    created_by_member_id
  ) VALUES (
    p_family_id,
    v_title,
    v_shopping_date,
    'OPEN',
    p_project_id,
    p_project_task_id,
    v_caller.id
  )
  RETURNING id INTO v_list_id;

  RETURN v_list_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_shopping_list(uuid, text, date, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_shopping_list(uuid, text, date, uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.upsert_shopping_item(
  p_shopping_list_id uuid,
  p_item_id uuid DEFAULT NULL,
  p_item_name text DEFAULT '',
  p_quantity_label text DEFAULT '',
  p_expense_account_id uuid DEFAULT NULL,
  p_estimated_paisa bigint DEFAULT 0,
  p_actual_paisa bigint DEFAULT 0,
  p_is_bought boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list            public.shopping_lists;
  v_caller          public.family_members;
  v_expense_acc     public.accounts;
  v_item_name       text;
  v_quantity_label  text;
  v_next_sort_order int;
  v_item_id         uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id is required';
  END IF;

  SELECT *
  INTO v_list
  FROM public.shopping_lists AS sl
  WHERE sl.id = p_shopping_list_id
  FOR UPDATE;

  IF v_list.id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_LIST_NOT_FOUND: Shopping list not found';
  END IF;

  v_caller := public.current_active_member(v_list.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_list.status = 'POSTED' THEN
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Cannot modify items on a posted shopping list';
  END IF;

  v_item_name := btrim(p_item_name, E' \t\r\n');
  IF v_item_name IS NULL OR v_item_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Item name must be non-blank';
  END IF;

  v_quantity_label := COALESCE(btrim(p_quantity_label, E' \t\r\n'), '');

  IF p_expense_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_expense_account_id is required';
  END IF;

  SELECT *
  INTO v_expense_acc
  FROM public.accounts AS a
  WHERE a.id = p_expense_account_id;

  IF v_expense_acc.id IS NULL OR v_expense_acc.family_id IS DISTINCT FROM v_list.family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Expense account does not belong to this family';
  END IF;

  IF v_expense_acc.account_type <> 'EXPENSE' OR v_expense_acc.subtype <> 'CATEGORY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Shopping item account must be an EXPENSE category';
  END IF;

  IF v_expense_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Expense category is archived';
  END IF;

  IF p_estimated_paisa IS NULL OR p_estimated_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_estimated_paisa must be >= 0';
  END IF;

  IF p_actual_paisa IS NULL OR p_actual_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_actual_paisa must be >= 0';
  END IF;

  IF p_is_bought IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_bought must not be null';
  END IF;

  IF p_item_id IS NULL THEN
    SELECT COALESCE(MAX(sli.sort_order), 0) + 1
    INTO v_next_sort_order
    FROM public.shopping_list_items AS sli
    WHERE sli.shopping_list_id = p_shopping_list_id;

    INSERT INTO public.shopping_list_items (
      shopping_list_id,
      family_id,
      item_name,
      quantity_label,
      expense_account_id,
      estimated_paisa,
      actual_paisa,
      is_bought,
      sort_order
    ) VALUES (
      p_shopping_list_id,
      v_list.family_id,
      v_item_name,
      v_quantity_label,
      p_expense_account_id,
      p_estimated_paisa,
      p_actual_paisa,
      p_is_bought,
      v_next_sort_order
    )
    RETURNING id INTO v_item_id;
  ELSE
    UPDATE public.shopping_list_items
    SET
      item_name = v_item_name,
      quantity_label = v_quantity_label,
      expense_account_id = p_expense_account_id,
      estimated_paisa = p_estimated_paisa,
      actual_paisa = p_actual_paisa,
      is_bought = p_is_bought
    WHERE id = p_item_id
      AND shopping_list_id = p_shopping_list_id
      AND family_id = v_list.family_id
    RETURNING id INTO v_item_id;

    IF v_item_id IS NULL THEN
      RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found in this shopping list';
    END IF;
  END IF;

  RETURN v_item_id;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_shopping_item(uuid, uuid, text, text, uuid, bigint, bigint, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_shopping_item(uuid, uuid, text, text, uuid, bigint, bigint, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.delete_shopping_item(
  p_item_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list_id uuid;
  v_list    public.shopping_lists;
  v_caller  public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_item_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_item_id is required';
  END IF;

  SELECT sli.shopping_list_id
  INTO v_list_id
  FROM public.shopping_list_items AS sli
  WHERE sli.id = p_item_id;

  IF v_list_id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found';
  END IF;

  -- Lock parent shopping_lists row first to preserve lock ordering with upsert/post RPCs.
  SELECT *
  INTO v_list
  FROM public.shopping_lists AS sl
  WHERE sl.id = v_list_id
  FOR UPDATE;

  IF v_list.id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_LIST_NOT_FOUND: Shopping list not found';
  END IF;

  v_caller := public.current_active_member(v_list.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_list.status = 'POSTED' THEN
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Cannot delete items from a posted shopping list';
  END IF;

  DELETE FROM public.shopping_list_items
  WHERE id = p_item_id
    AND shopping_list_id = v_list.id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_shopping_item(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_shopping_item(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_shopping_lists(
  p_family_id uuid
)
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

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  WITH list_items_agg AS (
    SELECT
      sli.shopping_list_id,
      COALESCE(SUM(sli.estimated_paisa), 0)::bigint AS total_estimated_paisa,
      COALESCE(SUM(CASE WHEN sli.is_bought THEN sli.actual_paisa ELSE 0 END), 0)::bigint AS total_actual_paisa,
      COUNT(*) FILTER (WHERE sli.is_bought = true)::int AS bought_count,
      COUNT(*)::int AS total_items,
      jsonb_agg(
        jsonb_build_object(
          'id', sli.id,
          'item_name', sli.item_name,
          'quantity_label', sli.quantity_label,
          'expense_account_id', sli.expense_account_id,
          'expense_account_name', a.name,
          'estimated_paisa', sli.estimated_paisa,
          'actual_paisa', sli.actual_paisa,
          'is_bought', sli.is_bought,
          'sort_order', sli.sort_order
        )
        ORDER BY sli.sort_order ASC, sli.created_at ASC, sli.id ASC
      ) AS items
    FROM public.shopping_list_items AS sli
    JOIN public.accounts AS a
      ON a.id = sli.expense_account_id
    WHERE sli.family_id = p_family_id
    GROUP BY sli.shopping_list_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', sl.id,
        'title', sl.title,
        'shopping_date', to_char(sl.shopping_date, 'YYYY-MM-DD'),
        'status', sl.status,
        'project_id', sl.project_id,
        'project_task_id', sl.project_task_id,
        'posted_journal_entry_id', sl.posted_journal_entry_id,
        'created_by_name', fm.display_name,
        'total_estimated_paisa', COALESCE(lia.total_estimated_paisa, 0)::bigint,
        'total_actual_paisa', COALESCE(lia.total_actual_paisa, 0)::bigint,
        'bought_count', COALESCE(lia.bought_count, 0)::int,
        'total_items', COALESCE(lia.total_items, 0)::int,
        'items', COALESCE(lia.items, '[]'::jsonb)
      )
      ORDER BY sl.status ASC, sl.shopping_date DESC, sl.created_at DESC, sl.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.shopping_lists AS sl
  JOIN public.family_members AS fm
    ON fm.id = sl.created_by_member_id
  LEFT JOIN list_items_agg AS lia
    ON lia.shopping_list_id = sl.id
  WHERE sl.family_id = p_family_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_shopping_lists(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_shopping_lists(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.post_shopping_list_to_ledger(
  p_shopping_list_id uuid,
  p_client_tx_id uuid,
  p_from_account_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_attributed_member_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list                 public.shopping_lists;
  v_caller               public.family_members;
  v_from_acc             public.accounts;
  v_from_is_liquid       boolean;
  v_attributed_member_id uuid;
  v_entry_date           date;
  v_total_actual_paisa   bigint := 0;
  v_entry_id             uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL OR p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id and p_client_tx_id are required';
  END IF;

  SELECT *
  INTO v_list
  FROM public.shopping_lists AS sl
  WHERE sl.id = p_shopping_list_id
  FOR UPDATE;

  IF v_list.id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_LIST_NOT_FOUND: Shopping list not found';
  END IF;

  v_caller := public.current_active_member(v_list.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_list.status = 'POSTED' THEN
    IF v_list.posted_journal_entry_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = v_list.posted_journal_entry_id
        AND je.family_id = v_list.family_id
        AND je.client_tx_id = p_client_tx_id
    ) THEN
      RETURN v_list.posted_journal_entry_id;
    END IF;
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Shopping list has already been posted to the ledger';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.journal_entries AS je
    WHERE je.family_id = v_list.family_id
      AND je.client_tx_id = p_client_tx_id
  ) THEN
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  PERFORM public._assert_entry_date_unlocked(v_list.family_id, v_entry_date);

  IF p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_from_account_id is required';
  END IF;

  SELECT *
  INTO v_from_acc
  FROM public.accounts AS a
  WHERE a.id = p_from_account_id
  FOR SHARE;

  IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM v_list.family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
  END IF;

  IF v_from_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
  END IF;

  v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  IF NOT (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Expense funding account must be liquid ASSET or CREDIT_CARD';
  END IF;

  IF v_caller.role = 'MEMBER' THEN
    IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> v_caller.id) THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
    END IF;
  END IF;

  IF v_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := v_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, v_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = v_list.family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  SELECT COALESCE(SUM(sli.actual_paisa), 0)::bigint
  INTO v_total_actual_paisa
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0;

  IF v_total_actual_paisa <= 0 THEN
    RAISE EXCEPTION 'NO_BOUGHT_ITEMS_WITH_PRICE: At least one bought item with actual price > 0 is required';
  END IF;

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    project_id,
    project_task_id
  ) VALUES (
    v_list.family_id,
    p_client_tx_id,
    v_entry_date,
    'EXPENSE',
    NULL,
    'বাজারের লিস্ট: ' || v_list.title,
    v_caller.id,
    v_attributed_member_id,
    v_list.project_id,
    v_list.project_task_id
  )
  RETURNING id INTO v_entry_id;

  -- One Dr line per distinct EXPENSE category.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  SELECT
    v_entry_id,
    sli.expense_account_id,
    SUM(sli.actual_paisa)::bigint,
    0::bigint
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0
  GROUP BY sli.expense_account_id;

  -- One Cr line on the funding account for the full bought total.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_from_account_id, 0, v_total_actual_paisa);

  UPDATE public.shopping_lists
  SET
    status = 'POSTED',
    posted_journal_entry_id = v_entry_id,
    posted_by_member_id = v_caller.id,
    posted_at = now()
  WHERE id = p_shopping_list_id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_shopping_list_to_ledger(uuid, uuid, uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_shopping_list_to_ledger(uuid, uuid, uuid, date, uuid) TO authenticated;
