-- Restore authorized organizer scanner access without exposing ticket rows,
-- QR codes, attendee contact details, or unrelated organizer data.
-- Requires the active schema and authorization helpers from migrations 101-104.

DO $$
BEGIN
  IF to_regprocedure('public.has_organizer_permission(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'Migration 092 must be applied before migration 105';
  END IF;
  IF to_regprocedure('public.qpassa_is_approved_organizer_owner(uuid)') IS NULL
    OR to_regprocedure('public.is_marketplace_enabled()') IS NULL THEN
    RAISE EXCEPTION 'Migrations 102-104 must be applied before migration 105';
  END IF;
  IF to_regprocedure('public.qpassa_require_approved_organizer_event_publication()') IS NULL
    OR to_regprocedure('public.qpassa_guard_free_order_organizer()') IS NULL THEN
    RAISE EXCEPTION 'Migration 104 trigger functions are required before migration 105';
  END IF;
  IF to_regclass('public.organizers') IS NULL
    OR to_regclass('public.events') IS NULL
    OR to_regclass('public.organizer_members') IS NULL
    OR to_regclass('public.organizer_roles') IS NULL
    OR to_regclass('public.tickets') IS NULL THEN
    RAISE EXCEPTION 'Required organizer, event, membership, role, or ticket tables are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'organizers' AND column_name = 'visibility'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'events' AND column_name = 'deleted_at'
  ) THEN
    RAISE EXCEPTION 'Migrations 101-102 must provide organizer visibility and event archive columns';
  END IF;
END;
$$;

-- API roles need USAGE to resolve public objects. Revoke only CREATE so they
-- cannot add objects to SECURITY DEFINER search paths; existing USAGE grants
-- remain unchanged. service_role is included alongside client API roles.
REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated, service_role;

-- Keep the publication guard trigger-only; do not leave its default PUBLIC
-- EXECUTE grant available to API roles.
REVOKE EXECUTE ON FUNCTION public.qpassa_require_approved_organizer_event_publication()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public.qpassa_guard_free_order_organizer()
  FROM PUBLIC, anon, authenticated, service_role;

-- Active members with the existing check-in permission can hydrate only their
-- own active membership and the role assigned to that membership.
ALTER TABLE public.organizer_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organizer_roles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS organizer_members_self_checkin_read ON public.organizer_members;
CREATE POLICY organizer_members_self_checkin_read ON public.organizer_members
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    AND status = 'active'
    AND public.has_organizer_permission(organizer_id, 'checkin')
  );

DROP POLICY IF EXISTS organizer_roles_assigned_checkin_read ON public.organizer_roles;
CREATE POLICY organizer_roles_assigned_checkin_read ON public.organizer_roles
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.organizer_members m
    WHERE m.role_id = organizer_roles.id
      AND m.organizer_id = organizer_roles.organizer_id
      AND m.user_id = auth.uid()
      AND m.status = 'active'
      AND public.has_organizer_permission(m.organizer_id, 'checkin')
  ));

-- A check-in-authorized member may load only the approved organization they
-- belong to, including private organizations that are not publicly discoverable.
DROP POLICY IF EXISTS organizers_approved_public_read ON public.organizers;
CREATE POLICY organizers_approved_public_read ON public.organizers
  FOR SELECT TO anon, authenticated
  USING (
    (account_status = 'approved' AND visibility = 'public')
    OR user_id = auth.uid()
    OR public.is_platform_admin()
  );

-- Keep scanner authorization in an authenticated-only policy: the helper is
-- intentionally not executable by anon, and public discovery must keep working.
DROP POLICY IF EXISTS organizers_checkin_member_read ON public.organizers;
CREATE POLICY organizers_checkin_member_read ON public.organizers
  FOR SELECT TO authenticated
  USING (
    account_status = 'approved'
    AND public.has_organizer_permission(id, 'checkin')
  );

-- Check-in members can load only events belonging to an organization for which
-- the existing approved-member check-in permission succeeds.
DROP POLICY IF EXISTS events_public_or_owner_read ON public.events;
CREATE POLICY events_public_or_owner_read ON public.events
  FOR SELECT TO anon, authenticated
  USING (
    (
      status = 'published'
      AND deleted_at IS NULL
      AND public.is_marketplace_enabled()
      AND EXISTS (
        SELECT 1 FROM public.organizers o
        WHERE o.id = events.organizer_id
          AND o.account_status = 'approved'
          AND o.visibility = 'public'
      )
    )
    OR public.qpassa_is_approved_organizer_owner(organizer_id)
    OR public.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.event_id = events.id AND o.customer_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS events_checkin_member_read ON public.events;
CREATE POLICY events_checkin_member_read ON public.events
  FOR SELECT TO authenticated
  USING (public.has_organizer_permission(organizer_id, 'checkin'));

-- Do not add scanner SELECT access to public.tickets. The existing
-- check_in_ticket SECURITY DEFINER RPC looks up the QR code, checks the
-- associated event's organizer permission, and returns only the scan result.
