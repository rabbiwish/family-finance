-- Super Admin Remote Control, User Access Governance & Push Notification Infrastructure

CREATE TABLE IF NOT EXISTS public.app_admins (
  email TEXT PRIMARY KEY,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  role TEXT NOT NULL DEFAULT 'SUPER_ADMIN' CHECK (role IN ('SUPER_ADMIN', 'SUPPORT')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.app_admins (email, role)
VALUES ('rokibul.raj@gmail.com', 'SUPER_ADMIN')
ON CONFLICT (email) DO NOTHING;

UPDATE public.app_admins AS a
SET user_id = u.id
FROM auth.users AS u
WHERE lower(a.email) = lower(u.email)
  AND a.user_id IS NULL;

CREATE OR REPLACE FUNCTION public.is_app_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT := lower(COALESCE(auth.jwt()->>'email', ''));
BEGIN
  IF v_uid IS NULL AND v_email = '' THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.app_admins AS a
    WHERE (v_uid IS NOT NULL AND a.user_id = v_uid)
       OR (v_email <> '' AND lower(a.email) = v_email)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.is_app_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_app_admin() TO anon, authenticated;

CREATE TABLE IF NOT EXISTS public.app_remote_config (
  id SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  maintenance_mode BOOLEAN NOT NULL DEFAULT false,
  maintenance_title_en TEXT NOT NULL DEFAULT 'Scheduled Maintenance',
  maintenance_title_bn TEXT NOT NULL DEFAULT 'সাময়িক রক্ষণাবেক্ষণ চলছে',
  maintenance_message_en TEXT NOT NULL DEFAULT 'We are upgrading Family Finance. Please check back shortly.',
  maintenance_message_bn TEXT NOT NULL DEFAULT 'অ্যাপসটি আপগ্রেড করা হচ্ছে। অনুগ্রহ করে কিছুক্ষণ পর আবার চেষ্টা করুন।',
  min_supported_build INT NOT NULL DEFAULT 1,
  latest_version_name TEXT NOT NULL DEFAULT '1.0.2',
  latest_build_number INT NOT NULL DEFAULT 3,
  update_url TEXT NOT NULL DEFAULT 'https://gofile.io/d/rfrrvRpS',
  announcement_enabled BOOLEAN NOT NULL DEFAULT false,
  announcement_title_en TEXT NOT NULL DEFAULT '',
  announcement_title_bn TEXT NOT NULL DEFAULT '',
  announcement_body_en TEXT NOT NULL DEFAULT '',
  announcement_body_bn TEXT NOT NULL DEFAULT '',
  announcement_type TEXT NOT NULL DEFAULT 'INFO' CHECK (announcement_type IN ('INFO', 'SUCCESS', 'WARNING')),
  feature_flags JSONB NOT NULL DEFAULT '{"investments":true,"credit_cards":true,"loans":true,"reconciliation":true,"planning":true,"reports_pdf":true}'::jsonb,
  web_push_vapid_key TEXT NOT NULL DEFAULT '',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by UUID REFERENCES auth.users(id)
);

INSERT INTO public.app_remote_config (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.user_access_controls (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  is_suspended BOOLEAN NOT NULL DEFAULT false,
  suspend_reason TEXT,
  plan_tier TEXT NOT NULL DEFAULT 'FREE' CHECK (plan_tier IN ('FREE', 'PRO', 'LIFETIME')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by UUID REFERENCES auth.users(id)
);

CREATE TABLE IF NOT EXISTS public.device_push_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  family_id UUID REFERENCES public.families(id) ON DELETE SET NULL,
  token TEXT NOT NULL UNIQUE,
  platform TEXT NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  device_label TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_device_push_tokens_user_active
  ON public.device_push_tokens (user_id, is_active);

CREATE INDEX IF NOT EXISTS idx_device_push_tokens_family_active
  ON public.device_push_tokens (family_id, is_active);

CREATE TABLE IF NOT EXISTS public.app_notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'ANNOUNCEMENT'
    CHECK (category IN ('ANNOUNCEMENT', 'UPDATE', 'REMINDER', 'FAMILY_ACTIVITY', 'ALERT')),
  target_type TEXT NOT NULL DEFAULT 'ALL' CHECK (target_type IN ('ALL', 'FAMILY', 'USER')),
  target_id UUID,
  action_route TEXT,
  push_sent_count INT NOT NULL DEFAULT 0,
  push_failed_count INT NOT NULL DEFAULT 0,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_app_notifications_created_at
  ON public.app_notifications (created_at DESC);

CREATE TABLE IF NOT EXISTS public.user_notification_reads (
  notification_id UUID NOT NULL REFERENCES public.app_notifications(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (notification_id, user_id)
);

-- Enable RLS across all control & push tables
ALTER TABLE public.app_admins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_remote_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_access_controls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_push_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_notification_reads ENABLE ROW LEVEL SECURITY;

-- app_admins policies
DROP POLICY IF EXISTS app_admins_select_self_or_admin ON public.app_admins;
CREATE POLICY app_admins_select_self_or_admin
  ON public.app_admins FOR SELECT TO authenticated
  USING (
    public.is_app_admin()
    OR lower(email) = lower(COALESCE(auth.jwt()->>'email', ''))
    OR user_id = auth.uid()
  );

-- app_remote_config policies
DROP POLICY IF EXISTS app_remote_config_read_all ON public.app_remote_config;
CREATE POLICY app_remote_config_read_all
  ON public.app_remote_config FOR SELECT TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS app_remote_config_admin_write ON public.app_remote_config;
CREATE POLICY app_remote_config_admin_write
  ON public.app_remote_config FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- user_access_controls policies
DROP POLICY IF EXISTS user_access_controls_select_own_or_admin ON public.user_access_controls;
CREATE POLICY user_access_controls_select_own_or_admin
  ON public.user_access_controls FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin());

DROP POLICY IF EXISTS user_access_controls_admin_write ON public.user_access_controls;
CREATE POLICY user_access_controls_admin_write
  ON public.user_access_controls FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- device_push_tokens policies
DROP POLICY IF EXISTS device_push_tokens_own_crud ON public.device_push_tokens;
CREATE POLICY device_push_tokens_own_crud
  ON public.device_push_tokens FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_app_admin());

-- app_notifications policies
DROP POLICY IF EXISTS app_notifications_select_visible ON public.app_notifications;
CREATE POLICY app_notifications_select_visible
  ON public.app_notifications FOR SELECT TO authenticated
  USING (
    public.is_app_admin()
    OR target_type = 'ALL'
    OR (target_type = 'USER' AND target_id = auth.uid())
    OR (
      target_type = 'FAMILY'
      AND EXISTS (
        SELECT 1
        FROM public.family_members AS fm
        WHERE fm.family_id = app_notifications.target_id
          AND fm.user_id = auth.uid()
          AND fm.is_active = true
      )
    )
  );

DROP POLICY IF EXISTS app_notifications_admin_write ON public.app_notifications;
CREATE POLICY app_notifications_admin_write
  ON public.app_notifications FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- user_notification_reads policies
DROP POLICY IF EXISTS user_notification_reads_own ON public.user_notification_reads;
CREATE POLICY user_notification_reads_own
  ON public.user_notification_reads FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_app_admin());

-- Enable Realtime safely for remote config and notifications
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.app_remote_config;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.app_notifications;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

-- 1) Public/User App Control State
CREATE OR REPLACE FUNCTION public.get_app_control_state()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_config public.app_remote_config;
  v_access public.user_access_controls;
  v_is_admin BOOLEAN := public.is_app_admin();
  v_unread INT := 0;
BEGIN
  SELECT * INTO v_config FROM public.app_remote_config WHERE id = 1;
  IF NOT FOUND THEN
    INSERT INTO public.app_remote_config (id) VALUES (1)
    ON CONFLICT (id) DO NOTHING;
    SELECT * INTO v_config FROM public.app_remote_config WHERE id = 1;
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT * INTO v_access
    FROM public.user_access_controls
    WHERE user_id = v_uid;

    SELECT count(*)::INT INTO v_unread
    FROM public.app_notifications AS n
    WHERE (
      n.target_type = 'ALL'
      OR (n.target_type = 'USER' AND n.target_id = v_uid)
      OR (
        n.target_type = 'FAMILY'
        AND EXISTS (
          SELECT 1
          FROM public.family_members AS fm
          WHERE fm.family_id = n.target_id
            AND fm.user_id = v_uid
            AND fm.is_active = true
        )
      )
    )
    AND NOT EXISTS (
      SELECT 1
      FROM public.user_notification_reads AS r
      WHERE r.notification_id = n.id
        AND r.user_id = v_uid
    );
  END IF;

  RETURN jsonb_build_object(
    'config', to_jsonb(v_config),
    'is_admin', v_is_admin,
    'user_access', jsonb_build_object(
      'is_suspended', COALESCE(v_access.is_suspended, false),
      'suspend_reason', v_access.suspend_reason,
      'plan_tier', COALESCE(v_access.plan_tier, 'FREE')
    ),
    'unread_notifications_count', COALESCE(v_unread, 0)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_app_control_state() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_app_control_state() TO anon, authenticated;

-- 2) Register device FCM token
CREATE OR REPLACE FUNCTION public.register_push_token(
  p_token TEXT,
  p_platform TEXT,
  p_device_label TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_family_id UUID;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_token IS NULL OR trim(p_token) = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_token is required';
  END IF;
  IF p_platform NOT IN ('android', 'ios', 'web') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid platform %', p_platform;
  END IF;

  SELECT fm.family_id INTO v_family_id
  FROM public.family_members AS fm
  WHERE fm.user_id = v_uid AND fm.is_active = true
  LIMIT 1;

  INSERT INTO public.device_push_tokens (
    user_id, family_id, token, platform, device_label, is_active, last_seen_at
  )
  VALUES (
    v_uid, v_family_id, trim(p_token), p_platform, NULLIF(trim(COALESCE(p_device_label, '')), ''), true, now()
  )
  ON CONFLICT (token) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      family_id = EXCLUDED.family_id,
      platform = EXCLUDED.platform,
      device_label = COALESCE(EXCLUDED.device_label, public.device_push_tokens.device_label),
      is_active = true,
      last_seen_at = now();
END;
$$;

REVOKE ALL ON FUNCTION public.register_push_token(TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_push_token(TEXT, TEXT, TEXT) TO authenticated;

-- 3) Unregister device FCM token (e.g. sign out or toggle off)
CREATE OR REPLACE FUNCTION public.unregister_push_token(p_token TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_token IS NULL OR trim(p_token) = '' THEN
    RETURN;
  END IF;

  UPDATE public.device_push_tokens
  SET is_active = false,
      last_seen_at = now()
  WHERE token = trim(p_token)
    AND (user_id = v_uid OR public.is_app_admin());
END;
$$;

REVOKE ALL ON FUNCTION public.unregister_push_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unregister_push_token(TEXT) TO authenticated;

-- 4) List current user's notifications
CREATE OR REPLACE FUNCTION public.list_my_notifications(p_limit INT DEFAULT 50)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  RETURN COALESCE(
    (
      SELECT jsonb_agg(row_to_json(t))
      FROM (
        SELECT
          n.id,
          n.title,
          n.body,
          n.category,
          n.target_type,
          n.target_id,
          n.action_route,
          n.created_at,
          (r.notification_id IS NOT NULL) AS is_read
        FROM public.app_notifications AS n
        LEFT JOIN public.user_notification_reads AS r
          ON r.notification_id = n.id AND r.user_id = v_uid
        WHERE n.target_type = 'ALL'
           OR (n.target_type = 'USER' AND n.target_id = v_uid)
           OR (
             n.target_type = 'FAMILY'
             AND EXISTS (
               SELECT 1
               FROM public.family_members AS fm
               WHERE fm.family_id = n.target_id
                 AND fm.user_id = v_uid
                 AND fm.is_active = true
             )
           )
        ORDER BY n.created_at DESC
        LIMIT v_limit
      ) AS t
    ),
    '[]'::jsonb
  );
END;
$$;

REVOKE ALL ON FUNCTION public.list_my_notifications(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_my_notifications(INT) TO authenticated;

-- 5) Mark single or all notifications read
CREATE OR REPLACE FUNCTION public.mark_notification_read(p_notification_id UUID DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_notification_id IS NOT NULL THEN
    INSERT INTO public.user_notification_reads (notification_id, user_id)
    SELECT n.id, v_uid
    FROM public.app_notifications AS n
    WHERE n.id = p_notification_id
      AND (
        n.target_type = 'ALL'
        OR (n.target_type = 'USER' AND n.target_id = v_uid)
        OR (
          n.target_type = 'FAMILY'
          AND EXISTS (
            SELECT 1
            FROM public.family_members AS fm
            WHERE fm.family_id = n.target_id
              AND fm.user_id = v_uid
              AND fm.is_active = true
          )
        )
      )
    ON CONFLICT (notification_id, user_id) DO NOTHING;
  ELSE
    INSERT INTO public.user_notification_reads (notification_id, user_id)
    SELECT n.id, v_uid
    FROM public.app_notifications AS n
    WHERE (
      n.target_type = 'ALL'
      OR (n.target_type = 'USER' AND n.target_id = v_uid)
      OR (
        n.target_type = 'FAMILY'
        AND EXISTS (
          SELECT 1
          FROM public.family_members AS fm
          WHERE fm.family_id = n.target_id
            AND fm.user_id = v_uid
            AND fm.is_active = true
        )
      )
    )
    ON CONFLICT (notification_id, user_id) DO NOTHING;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_notification_read(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(UUID) TO authenticated;

-- 6) Super Admin: update remote config singleton
CREATE OR REPLACE FUNCTION public.admin_update_remote_config(p_patch JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.app_remote_config;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  INSERT INTO public.app_remote_config (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

  UPDATE public.app_remote_config
  SET
    maintenance_mode = COALESCE((p_patch->>'maintenance_mode')::BOOLEAN, maintenance_mode),
    maintenance_title_en = COALESCE(p_patch->>'maintenance_title_en', maintenance_title_en),
    maintenance_title_bn = COALESCE(p_patch->>'maintenance_title_bn', maintenance_title_bn),
    maintenance_message_en = COALESCE(p_patch->>'maintenance_message_en', maintenance_message_en),
    maintenance_message_bn = COALESCE(p_patch->>'maintenance_message_bn', maintenance_message_bn),
    min_supported_build = GREATEST(1, COALESCE((p_patch->>'min_supported_build')::INT, min_supported_build)),
    latest_version_name = COALESCE(NULLIF(trim(p_patch->>'latest_version_name'), ''), latest_version_name),
    latest_build_number = GREATEST(1, COALESCE((p_patch->>'latest_build_number')::INT, latest_build_number)),
    update_url = COALESCE(p_patch->>'update_url', update_url),
    announcement_enabled = COALESCE((p_patch->>'announcement_enabled')::BOOLEAN, announcement_enabled),
    announcement_title_en = COALESCE(p_patch->>'announcement_title_en', announcement_title_en),
    announcement_title_bn = COALESCE(p_patch->>'announcement_title_bn', announcement_title_bn),
    announcement_body_en = COALESCE(p_patch->>'announcement_body_en', announcement_body_en),
    announcement_body_bn = COALESCE(p_patch->>'announcement_body_bn', announcement_body_bn),
    announcement_type = CASE
      WHEN p_patch->>'announcement_type' IN ('INFO', 'SUCCESS', 'WARNING')
        THEN p_patch->>'announcement_type'
      ELSE announcement_type
    END,
    feature_flags = CASE
      WHEN p_patch ? 'feature_flags' AND jsonb_typeof(p_patch->'feature_flags') = 'object'
        THEN COALESCE(feature_flags, '{}'::jsonb) || (p_patch->'feature_flags')
      ELSE feature_flags
    END,
    web_push_vapid_key = CASE
      WHEN p_patch ? 'web_push_vapid_key'
        THEN trim(COALESCE(p_patch->>'web_push_vapid_key', ''))
      ELSE web_push_vapid_key
    END,
    updated_at = now(),
    updated_by = v_uid
  WHERE id = 1
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_update_remote_config(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_remote_config(JSONB) TO authenticated;

-- 7) Super Admin: overview stats + users + families
CREATE OR REPLACE FUNCTION public.admin_get_overview()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_stats JSONB;
  v_users JSONB;
  v_families JSONB;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  SELECT jsonb_build_object(
    'total_users', (SELECT count(*)::INT FROM auth.users),
    'suspended_users', (SELECT count(*)::INT FROM public.user_access_controls WHERE is_suspended = true),
    'pro_users', (SELECT count(*)::INT FROM public.user_access_controls WHERE plan_tier IN ('PRO', 'LIFETIME')),
    'total_families', (SELECT count(*)::INT FROM public.families),
    'active_push_devices', (SELECT count(*)::INT FROM public.device_push_tokens WHERE is_active = true),
    'total_notifications', (SELECT count(*)::INT FROM public.app_notifications),
    'total_push_sent', (SELECT COALESCE(sum(push_sent_count), 0)::INT FROM public.app_notifications)
  ) INTO v_stats;

  SELECT COALESCE(jsonb_agg(row_to_json(u_row)), '[]'::jsonb)
  INTO v_users
  FROM (
    SELECT
      u.id AS user_id,
      COALESCE(u.email, '') AS email,
      COALESCE(
        NULLIF(u.raw_user_meta_data->>'display_name', ''),
        NULLIF(u.raw_user_meta_data->>'full_name', ''),
        fm.display_name,
        split_part(COALESCE(u.email, 'User'), '@', 1)
      ) AS display_name,
      fm.family_id,
      f.name AS family_name,
      fm.role::TEXT AS member_role,
      EXISTS (
        SELECT 1 FROM public.app_admins AS a
        WHERE a.user_id = u.id OR lower(a.email) = lower(COALESCE(u.email, ''))
      ) AS is_admin,
      COALESCE(uac.is_suspended, false) AS is_suspended,
      uac.suspend_reason,
      COALESCE(uac.plan_tier, 'FREE') AS plan_tier,
      (
        SELECT count(*)::INT
        FROM public.device_push_tokens AS d
        WHERE d.user_id = u.id AND d.is_active = true
      ) AS active_devices,
      u.created_at
    FROM auth.users AS u
    LEFT JOIN LATERAL (
      SELECT fm_inner.family_id, fm_inner.role, fm_inner.display_name
      FROM public.family_members AS fm_inner
      WHERE fm_inner.user_id = u.id AND fm_inner.is_active = true
      ORDER BY fm_inner.joined_at DESC
      LIMIT 1
    ) AS fm ON true
    LEFT JOIN public.families AS f ON f.id = fm.family_id
    LEFT JOIN public.user_access_controls AS uac ON uac.user_id = u.id
    ORDER BY u.created_at ASC
  ) AS u_row;

  SELECT COALESCE(jsonb_agg(row_to_json(f_row)), '[]'::jsonb)
  INTO v_families
  FROM (
    SELECT
      f.id AS family_id,
      f.name,
      f.currency_code,
      (
        SELECT count(*)::INT
        FROM public.family_members AS fm
        WHERE fm.family_id = f.id AND fm.is_active = true
      ) AS member_count,
      (
        SELECT count(*)::INT
        FROM public.device_push_tokens AS d
        WHERE d.family_id = f.id AND d.is_active = true
      ) AS active_devices
    FROM public.families AS f
    ORDER BY f.created_at ASC
  ) AS f_row;

  RETURN jsonb_build_object(
    'stats', v_stats,
    'users', v_users,
    'families', v_families
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_get_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_overview() TO authenticated;

-- 8) Super Admin: update user suspension / plan tier
CREATE OR REPLACE FUNCTION public.admin_set_user_access(
  p_user_id UUID,
  p_is_suspended BOOLEAN,
  p_suspend_reason TEXT DEFAULT NULL,
  p_plan_tier TEXT DEFAULT 'FREE'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.user_access_controls;
  v_target_email TEXT;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_user_id is required';
  END IF;
  IF p_plan_tier NOT IN ('FREE', 'PRO', 'LIFETIME') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid plan_tier %', p_plan_tier;
  END IF;

  SELECT lower(COALESCE(email, '')) INTO v_target_email
  FROM auth.users WHERE id = p_user_id;

  IF p_is_suspended = true AND EXISTS (
    SELECT 1 FROM public.app_admins AS a
    WHERE a.user_id = p_user_id OR (v_target_email <> '' AND lower(a.email) = v_target_email)
  ) THEN
    RAISE EXCEPTION 'INVALID_ACTION: Cannot suspend a super admin account';
  END IF;

  INSERT INTO public.user_access_controls (
    user_id, is_suspended, suspend_reason, plan_tier, updated_at, updated_by
  )
  VALUES (
    p_user_id,
    COALESCE(p_is_suspended, false),
    NULLIF(trim(COALESCE(p_suspend_reason, '')), ''),
    p_plan_tier,
    now(),
    v_uid
  )
  ON CONFLICT (user_id) DO UPDATE
  SET is_suspended = EXCLUDED.is_suspended,
      suspend_reason = EXCLUDED.suspend_reason,
      plan_tier = EXCLUDED.plan_tier,
      updated_at = now(),
      updated_by = v_uid
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_set_user_access(UUID, BOOLEAN, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_user_access(UUID, BOOLEAN, TEXT, TEXT) TO authenticated;

-- 9) Super Admin: create in-app notification fallback RPC
CREATE OR REPLACE FUNCTION public.admin_create_notification(
  p_title TEXT,
  p_body TEXT,
  p_category TEXT DEFAULT 'ANNOUNCEMENT',
  p_target_type TEXT DEFAULT 'ALL',
  p_target_id UUID DEFAULT NULL,
  p_action_route TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.app_notifications;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;
  IF trim(COALESCE(p_title, '')) = '' OR trim(COALESCE(p_body, '')) = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: title and body are required';
  END IF;
  IF p_category NOT IN ('ANNOUNCEMENT', 'UPDATE', 'REMINDER', 'FAMILY_ACTIVITY', 'ALERT') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid category %', p_category;
  END IF;
  IF p_target_type NOT IN ('ALL', 'FAMILY', 'USER') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid target_type %', p_target_type;
  END IF;
  IF p_target_type IN ('FAMILY', 'USER') AND p_target_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: target_id required for target_type %', p_target_type;
  END IF;

  INSERT INTO public.app_notifications (
    title, body, category, target_type, target_id, action_route, created_by
  )
  VALUES (
    trim(p_title), trim(p_body), p_category, p_target_type, p_target_id,
    NULLIF(trim(COALESCE(p_action_route, '')), ''), v_uid
  )
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_create_notification(TEXT, TEXT, TEXT, TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_notification(TEXT, TEXT, TEXT, TEXT, UUID, TEXT) TO authenticated;

-- 10) Super Admin: list sent notifications history
CREATE OR REPLACE FUNCTION public.admin_list_notifications(p_limit INT DEFAULT 50)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  RETURN COALESCE(
    (
      SELECT jsonb_agg(row_to_json(t))
      FROM (
        SELECT
          id, title, body, category, target_type, target_id,
          action_route, push_sent_count, push_failed_count, created_at
        FROM public.app_notifications
        ORDER BY created_at DESC
        LIMIT v_limit
      ) AS t
    ),
    '[]'::jsonb
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_notifications(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_notifications(INT) TO authenticated;
