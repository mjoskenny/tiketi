-- QPassa single platform-administrator model.
-- Additive compatibility migration; preserves existing rows and audit history.

DO $$
BEGIN
  IF to_regclass('public.platform_administrators') IS NOT NULL THEN
    ALTER TABLE public.platform_administrators
      DROP CONSTRAINT IF EXISTS platform_administrators_administrator_type_check;

    UPDATE public.platform_administrators
    SET administrator_type = 'admin', updated_at = NOW()
    WHERE administrator_type IS DISTINCT FROM 'admin';

    ALTER TABLE public.platform_administrators
      ADD CONSTRAINT platform_administrators_administrator_type_check
      CHECK (administrator_type = 'admin');
  END IF;
END $$;

-- Existing profile.role='admin' records remain backed by the trusted assignment table.
INSERT INTO public.platform_administrators (
  user_id, administrator_type, active, granted_by, granted_at
)
SELECT p.id, 'admin', TRUE, NULL, NOW()
FROM public.profiles p
WHERE p.role = 'admin'
ON CONFLICT (user_id) DO UPDATE
SET administrator_type = 'admin', active = TRUE, revoked_at = NULL, updated_at = NOW();

CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.platform_administrators
    WHERE user_id = auth.uid()
      AND administrator_type = 'admin'
      AND active = TRUE
      AND revoked_at IS NULL
  );
$$;

REVOKE ALL ON FUNCTION public.is_platform_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO authenticated;

-- Compatibility alias for any existing migration/UI dependency.
CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_platform_admin();
$$;

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO authenticated;

-- Normalize permission role names and preserve one complete catalog for the role.
DO $$
BEGIN
  IF to_regclass('public.platform_role_permissions') IS NOT NULL THEN
    ALTER TABLE public.platform_role_permissions
      DROP CONSTRAINT IF EXISTS platform_role_permissions_role_check;

    -- Every legacy role becomes 'admin', so remove permission collisions first.
    -- Prefer an existing admin row; otherwise keep the row with the lowest id.
    WITH ranked_permissions AS (
      SELECT ctid,
             ROW_NUMBER() OVER (
               PARTITION BY permission_id
               ORDER BY (role = 'admin') DESC, id
             ) AS duplicate_rank
      FROM public.platform_role_permissions
    )
    DELETE FROM public.platform_role_permissions target
    USING ranked_permissions ranked
    WHERE target.ctid = ranked.ctid
      AND ranked.duplicate_rank > 1;

    UPDATE public.platform_role_permissions
    SET role = 'admin'
    WHERE role IS DISTINCT FROM 'admin';

    ALTER TABLE public.platform_role_permissions
      ADD CONSTRAINT platform_role_permissions_role_check
      CHECK (role = 'admin');
  END IF;
END $$;

INSERT INTO public.platform_role_permissions (role, permission_id)
SELECT 'admin', id
FROM public.platform_permissions
ON CONFLICT (role, permission_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.has_platform_permission(p_permission_key TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_platform_admin()
  AND EXISTS (
    SELECT 1
    FROM public.platform_role_permissions rp
    JOIN public.platform_permissions p ON p.id = rp.permission_id
    WHERE rp.role = 'admin'
      AND p.permission_key = p_permission_key
  );
$$;

REVOKE ALL ON FUNCTION public.has_platform_permission(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_platform_permission(TEXT) TO authenticated;

-- Replace provisioning RPC with a single platform-admin role.
CREATE OR REPLACE FUNCTION public.set_platform_administrator(
  p_user_id UUID,
  p_administrator_type TEXT DEFAULT 'admin',
  p_active BOOLEAN DEFAULT TRUE,
  p_reason TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_profile public.profiles%ROWTYPE;
  existing public.platform_administrators%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Platform administrator access required';
  END IF;
  IF p_administrator_type NOT IN ('admin', 'regular', 'super') THEN
    RAISE EXCEPTION 'Invalid platform administrator role';
  END IF;
  IF p_user_id = auth.uid() AND NOT p_active THEN
    RAISE EXCEPTION 'A platform administrator cannot revoke their own access';
  END IF;

  SELECT * INTO target_profile FROM public.profiles WHERE id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'User profile not found'; END IF;

  SELECT * INTO existing FROM public.platform_administrators WHERE user_id = p_user_id;

  IF p_active THEN
    INSERT INTO public.platform_administrators (
      user_id, administrator_type, active, granted_by, granted_at, revoked_at, notes
    ) VALUES (
      p_user_id, 'admin', TRUE, auth.uid(), NOW(), NULL,
      NULLIF(BTRIM(COALESCE(p_reason, '')), '')
    )
    ON CONFLICT (user_id) DO UPDATE
    SET administrator_type = 'admin', active = TRUE,
        granted_by = auth.uid(), granted_at = NOW(), revoked_at = NULL,
        notes = COALESCE(EXCLUDED.notes, public.platform_administrators.notes),
        updated_at = NOW();
  ELSE
    IF NOT FOUND THEN RAISE EXCEPTION 'Platform administrator assignment not found'; END IF;
    IF (SELECT COUNT(*) FROM public.platform_administrators
        WHERE administrator_type = 'admin' AND active = TRUE AND revoked_at IS NULL) <= 1 THEN
      RAISE EXCEPTION 'Cannot remove the last active platform administrator';
    END IF;

    UPDATE public.platform_administrators
    SET active = FALSE, revoked_at = NOW(),
        notes = NULLIF(BTRIM(COALESCE(p_reason, '')), ''), updated_at = NOW()
    WHERE user_id = p_user_id;
  END IF;

  PERFORM public.record_platform_audit_event(
    CASE WHEN p_active THEN 'platform_admin_assigned' ELSE 'platform_admin_revoked' END,
    'platform_administrator', p_user_id::TEXT, NULL, NULL,
    jsonb_build_object('administrator_type', 'admin', 'reason', NULLIF(BTRIM(COALESCE(p_reason, '')), ''))
  );

  RETURN p_user_id;
END;
$$;

REVOKE ALL ON FUNCTION public.set_platform_administrator(UUID, TEXT, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_platform_administrator(UUID, TEXT, BOOLEAN, TEXT) TO authenticated;

DROP POLICY IF EXISTS "platform_administrators_super_read" ON public.platform_administrators;
DROP POLICY IF EXISTS "platform_administrators_platform_read" ON public.platform_administrators;
CREATE POLICY "platform_administrators_platform_read"
ON public.platform_administrators FOR SELECT TO authenticated
USING (public.is_platform_admin() OR user_id = auth.uid());

DROP POLICY IF EXISTS "platform_audit_events_super_read" ON public.platform_audit_events;
CREATE POLICY "platform_audit_events_platform_read"
ON public.platform_audit_events FOR SELECT TO authenticated
USING (public.is_platform_admin());
