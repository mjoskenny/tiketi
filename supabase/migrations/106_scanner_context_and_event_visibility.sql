-- Keep scanner access limited to the organization label/avatar and events
-- that the existing check-in RPC can accept as live, published events.
-- Requires migration 105's check-in membership policies and privilege fixes.

DO $$
BEGIN
  IF to_regprocedure('public.has_organizer_permission(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'Migration 092 organizer permission helper is required before migration 106';
  END IF;
  IF to_regclass('public.organizers') IS NULL OR to_regclass('public.events') IS NULL THEN
    RAISE EXCEPTION 'Organizer and event tables are required before migration 106';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'organizers' AND column_name = 'account_status'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'organizers' AND column_name = 'logo_url'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'events' AND column_name = 'end_date'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'events' AND column_name = 'end_time'
  ) THEN
    RAISE EXCEPTION 'Required organizer or event lifecycle columns are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'organizer_members'
      AND policyname = 'organizer_members_self_checkin_read'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'organizer_roles'
      AND policyname = 'organizer_roles_assigned_checkin_read'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'organizers'
      AND policyname = 'organizers_approved_public_read'
  ) THEN
    RAISE EXCEPTION 'Migration 105 check-in membership and baseline organizer policies are required';
  END IF;
END;
$$;

-- Scanners need only the workspace identity shown by the dashboard switcher.
-- The view runs with its trusted owner privileges and applies the existing
-- approved-organization check-in authorization before exposing these columns.
CREATE OR REPLACE VIEW public.organizer_checkin_context
WITH (security_barrier = true)
AS
SELECT o.id, o.name, o.logo_url
FROM public.organizers o
WHERE o.account_status = 'approved'
  AND public.has_organizer_permission(o.id, 'checkin');

REVOKE ALL ON public.organizer_checkin_context FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.organizer_checkin_context TO authenticated;
COMMENT ON VIEW public.organizer_checkin_context IS
  'Organization id, name, and logo for authenticated users with active check-in permission; excludes owner, contact, legal, verification, and application fields.';

-- The scanner dashboard reads event details from this view rather than the
-- general event listing, whose public-discovery policy also includes past
-- published events. These are the event fields used by the scanner UI; no
-- ticket, attendee, payment, or organizer-record columns are included.
CREATE OR REPLACE VIEW public.event_checkin_context
WITH (security_barrier = true)
AS
SELECT e.id, e.organizer_id, e.title, e.description, e.category, e.date,
  e.end_date, e.time, e.end_time, e.venue, e.city, e.cover_image, e.capacity,
  e.status, e.tags, e.refund_policy, e.entry_policy, e.terms_and_conditions,
  e.venue_latitude, e.venue_longitude, e.created_at
FROM public.events e
WHERE e.status = 'published'
  AND e.deleted_at IS NULL
  AND COALESCE(e.end_date, e.date) + COALESCE(
    e.end_time,
    CASE WHEN e.end_date IS NOT NULL THEN TIME '23:59:59' ELSE e.time END,
    TIME '23:59:59'
  ) >= NOW()
  AND public.has_organizer_permission(e.organizer_id, 'checkin');

REVOKE ALL ON public.event_checkin_context FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.event_checkin_context TO authenticated;
COMMENT ON VIEW public.event_checkin_context IS
  'Published, unarchived, unexpired event details for authenticated users with active check-in permission; no ticket or attendee records.';

-- Remove whole-row organizer access from scanner membership. Owners, admins,
-- and public discovery continue through organizers_approved_public_read.
DROP POLICY IF EXISTS organizers_checkin_member_read ON public.organizers;

-- Stop granting scanners whole event rows through events RLS. They use the
-- limited event_checkin_context view above; owner, admin, public-discovery,
-- and attendee-history policies on the base table remain unchanged.
DROP POLICY IF EXISTS events_checkin_member_read ON public.events;
