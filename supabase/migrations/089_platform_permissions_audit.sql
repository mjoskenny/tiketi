-- QPassa permission and audit foundation.
-- Additive: existing admins and agents remain intact.

CREATE TABLE IF NOT EXISTS public.platform_permissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  permission_key TEXT NOT NULL,
  description TEXT,
  category TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (permission_key)
);

CREATE TABLE IF NOT EXISTS public.platform_role_permissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  role TEXT NOT NULL CHECK (role = 'admin'),
  permission_id UUID NOT NULL REFERENCES public.platform_permissions(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (role, permission_id)
);

CREATE TABLE IF NOT EXISTS public.platform_audit_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT,
  organization_id UUID REFERENCES public.organizers(id) ON DELETE SET NULL,
  event_id UUID REFERENCES public.events(id) ON DELETE SET NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.platform_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_audit_events ENABLE ROW LEVEL SECURITY;

INSERT INTO public.platform_permissions (permission_key, description, category)
VALUES
  ('platform.dashboard.view', 'View platform operations dashboard', 'platform'),
  ('platform.settings.view', 'View platform settings', 'platform'),
  ('platform.settings.manage', 'Change platform settings', 'platform'),
  ('platform.audit_logs.view', 'View administrative audit logs', 'platform'),
  ('users.view', 'View user accounts', 'users'),
  ('users.search', 'Search user accounts', 'users'),
  ('users.support', 'Assist users with support issues', 'users'),
  ('users.suspend', 'Suspend user accounts', 'users'),
  ('admins.view', 'View administrator accounts', 'admins'),
  ('admins.create', 'Create administrator assignments', 'admins'),
  ('admins.update', 'Update administrator assignments', 'admins'),
  ('admins.deactivate', 'Deactivate administrator assignments', 'admins'),
  ('admins.permissions.manage', 'Manage administrator permissions', 'admins'),
  ('organizers.view', 'View organizer profiles', 'organizers'),
  ('organizers.support', 'Support organizers', 'organizers'),
  ('organizers.applications.view', 'View organizer applications', 'organizers'),
  ('organizers.applications.review', 'Approve or reject organizer applications', 'organizers'),
  ('organizers.verification.review', 'Review organizer verification', 'organizers'),
  ('organizers.badges.manage', 'Manage organizer verified badges', 'organizers'),
  ('events.view_all', 'View platform events', 'events'),
  ('events.moderate', 'Moderate platform events', 'events'),
  ('events.suspend', 'Suspend platform events', 'events'),
  ('events.manage_categories', 'Manage event categories', 'events'),
  ('tickets.view', 'View ticket records', 'ticketing'),
  ('tickets.search', 'Search ticket records', 'ticketing'),
  ('tickets.validate', 'Validate assigned-event tickets', 'ticketing'),
  ('orders.view', 'View orders', 'orders'),
  ('orders.search', 'Search orders', 'orders'),
  ('orders.support', 'Handle order support issues', 'orders'),
  ('finance.dashboard.view', 'View financial dashboard', 'finance'),
  ('finance.transactions.view', 'View transaction records', 'finance'),
  ('finance.withdrawals.view', 'View withdrawal records', 'finance'),
  ('finance.withdrawals.review', 'Review withdrawal requests', 'finance'),
  ('finance.payouts.manage', 'Manage payouts', 'finance'),
  ('finance.commissions.manage', 'Manage commission rules', 'finance'),
  ('agents.view', 'View agents', 'agents'),
  ('agents.invite', 'Invite agents', 'agents'),
  ('agents.assign', 'Assign agents', 'agents'),
  ('agents.update', 'Update agent assignments', 'agents'),
  ('agents.suspend', 'Suspend agents', 'agents'),
  ('agents.performance.view', 'View agent performance', 'agents')
ON CONFLICT (permission_key) DO NOTHING;

-- The platform administrator role receives the complete platform permission catalog.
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

CREATE OR REPLACE FUNCTION public.record_platform_audit_event(
  p_action TEXT,
  p_entity_type TEXT,
  p_entity_id TEXT DEFAULT NULL,
  p_organization_id UUID DEFAULT NULL,
  p_event_id UUID DEFAULT NULL,
  p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  audit_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Platform administrator access required';
  END IF;
  INSERT INTO public.platform_audit_events (
    actor_user_id, action, entity_type, entity_id,
    organization_id, event_id, metadata
  ) VALUES (
    auth.uid(), p_action, p_entity_type, p_entity_id,
    p_organization_id, p_event_id, COALESCE(p_metadata, '{}'::jsonb)
  )
  RETURNING id INTO audit_id;
  RETURN audit_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_platform_audit_event(TEXT, TEXT, TEXT, UUID, UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_platform_audit_event(TEXT, TEXT, TEXT, UUID, UUID, JSONB) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_platform_administrator(
  p_user_id UUID,
  p_administrator_type TEXT,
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
    RAISE EXCEPTION 'Invalid administrator type';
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
    SET administrator_type = 'admin',
        active = TRUE,
        granted_by = auth.uid(),
        granted_at = NOW(),
        revoked_at = NULL,
        notes = COALESCE(EXCLUDED.notes, public.platform_administrators.notes),
        updated_at = NOW();
  ELSE
    IF NOT FOUND THEN RAISE EXCEPTION 'Administrator assignment not found'; END IF;
    IF existing.administrator_type = 'admin'
       AND (SELECT COUNT(*) FROM public.platform_administrators
            WHERE administrator_type = 'admin' AND active = TRUE AND revoked_at IS NULL) <= 1 THEN
      RAISE EXCEPTION 'Cannot remove the last active platform administrator';
    END IF;

    UPDATE public.platform_administrators
    SET active = FALSE,
        revoked_at = NOW(),
        notes = NULLIF(BTRIM(COALESCE(p_reason, '')), ''),
        updated_at = NOW()
    WHERE user_id = p_user_id;
  END IF;

  PERFORM public.record_platform_audit_event(
    CASE WHEN p_active THEN 'admin_assigned' ELSE 'admin_revoked' END,
    'platform_administrator', p_user_id::TEXT, NULL, NULL,
    jsonb_build_object('administrator_type', p_administrator_type, 'reason', NULLIF(BTRIM(COALESCE(p_reason, '')), ''))
  );

  RETURN p_user_id;
END;
$$;

REVOKE ALL ON FUNCTION public.set_platform_administrator(UUID, TEXT, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_platform_administrator(UUID, TEXT, BOOLEAN, TEXT) TO authenticated;

DROP POLICY IF EXISTS "platform_permissions_read" ON public.platform_permissions;
CREATE POLICY "platform_permissions_read"
ON public.platform_permissions FOR SELECT TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_role_permissions_read" ON public.platform_role_permissions;
CREATE POLICY "platform_role_permissions_read"
ON public.platform_role_permissions FOR SELECT TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_audit_events_super_read" ON public.platform_audit_events;
CREATE POLICY "platform_audit_events_super_read"
ON public.platform_audit_events FOR SELECT TO authenticated
USING (public.is_platform_admin());
