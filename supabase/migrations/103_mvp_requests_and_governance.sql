-- QPassa MVP support, event cancellation, and organizer account governance.
-- This is a forward migration; it preserves all historical rows.
-- Apply 102_mvp_free_reservation_security.sql successfully before this file.

DO $$
BEGIN
  IF to_regprocedure('public.qpassa_is_approved_organizer_owner(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Apply migration 102_mvp_free_reservation_security.sql before migration 103';
  END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS public.account_deletion_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  requester_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  requester_email TEXT NOT NULL,
  reason TEXT,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'in_progress', 'completed', 'rejected')),
  reviewed_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  review_note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS account_deletion_requests_one_open_per_user
  ON public.account_deletion_requests(requester_id)
  WHERE requester_id IS NOT NULL AND status IN ('pending', 'in_progress');
ALTER TABLE public.account_deletion_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS account_deletion_request_owner_read ON public.account_deletion_requests;
DROP POLICY IF EXISTS account_deletion_request_admin_read ON public.account_deletion_requests;
CREATE POLICY account_deletion_request_owner_read ON public.account_deletion_requests
  FOR SELECT TO authenticated USING (requester_id = auth.uid() OR public.is_platform_admin());
CREATE POLICY account_deletion_request_admin_read ON public.account_deletion_requests
  FOR SELECT TO authenticated USING (public.is_platform_admin());
REVOKE ALL ON public.account_deletion_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.account_deletion_requests TO authenticated;

CREATE OR REPLACE FUNCTION public.request_my_account_deletion(p_reason TEXT DEFAULT NULL)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  request_id UUID;
  account_email TEXT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in to request account deletion'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT || ':account-deletion', 0));
  SELECT lower(email) INTO account_email FROM auth.users WHERE id = auth.uid();
  IF account_email IS NULL THEN RAISE EXCEPTION 'Account email could not be verified'; END IF;

  SELECT id INTO request_id FROM public.account_deletion_requests
  WHERE requester_id = auth.uid() AND status IN ('pending', 'in_progress')
  ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF request_id IS NOT NULL THEN RETURN request_id; END IF;

  INSERT INTO public.account_deletion_requests(requester_id, requester_email, reason)
  VALUES (auth.uid(), account_email, NULLIF(BTRIM(p_reason), ''))
  RETURNING id INTO request_id;
  RETURN request_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_my_account_deletion(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_my_account_deletion(TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_account_deletion_request(
  p_request_id UUID,
  p_decision TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN RAISE EXCEPTION 'Platform administrator access is required'; END IF;
  IF p_decision IS NULL OR p_decision NOT IN ('in_progress', 'completed', 'rejected') THEN
    RAISE EXCEPTION 'Unsupported account deletion decision';
  END IF;
  UPDATE public.account_deletion_requests
  SET status = p_decision, reviewed_by = auth.uid(), reviewed_at = NOW(),
      review_note = NULLIF(BTRIM(p_note), ''), updated_at = NOW()
  WHERE id = p_request_id AND status IN ('pending', 'in_progress');
  IF NOT FOUND THEN RAISE EXCEPTION 'Open account deletion request not found'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_review_account_deletion_request(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_account_deletion_request(UUID, TEXT, TEXT) TO authenticated;

CREATE TABLE IF NOT EXISTS public.organizer_event_cancellation_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id UUID NOT NULL REFERENCES public.events(id) ON DELETE CASCADE,
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE CASCADE,
  requested_by UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'approved', 'rejected')),
  reviewed_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  review_note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS organizer_event_one_pending_cancellation
  ON public.organizer_event_cancellation_requests(event_id) WHERE status = 'pending';
ALTER TABLE public.organizer_event_cancellation_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS organizer_cancellation_request_read ON public.organizer_event_cancellation_requests;
CREATE POLICY organizer_cancellation_request_read ON public.organizer_event_cancellation_requests
  FOR SELECT TO authenticated
  USING (public.is_platform_admin() OR public.qpassa_is_approved_organizer_owner(organizer_id));
REVOKE ALL ON public.organizer_event_cancellation_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organizer_event_cancellation_requests TO authenticated;

CREATE OR REPLACE FUNCTION public.request_event_cancellation(p_event_id UUID, p_reason TEXT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  event_organizer_id UUID;
  request_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in to request event cancellation'; END IF;
  IF NULLIF(BTRIM(p_reason), '') IS NULL THEN RAISE EXCEPTION 'Provide a reason for this request'; END IF;
  SELECT organizer_id INTO event_organizer_id FROM public.events
  WHERE id = p_event_id AND deleted_at IS NULL AND status = 'published' FOR UPDATE;
  IF NOT FOUND OR NOT public.qpassa_is_approved_organizer_owner(event_organizer_id) THEN
    RAISE EXCEPTION 'Only the approved event owner can request cancellation';
  END IF;
  SELECT id INTO request_id FROM public.organizer_event_cancellation_requests
  WHERE event_id = p_event_id AND status = 'pending' FOR UPDATE;
  IF request_id IS NOT NULL THEN RETURN request_id; END IF;
  INSERT INTO public.organizer_event_cancellation_requests(event_id, organizer_id, requested_by, reason)
  VALUES (p_event_id, event_organizer_id, auth.uid(), BTRIM(p_reason))
  RETURNING id INTO request_id;
  RETURN request_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_event_cancellation(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_event_cancellation(UUID, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_event_cancellation(
  p_request_id UUID,
  p_decision TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  target_event_id UUID;
BEGIN
  IF NOT public.is_platform_admin() THEN RAISE EXCEPTION 'Platform administrator access is required'; END IF;
  IF p_decision IS NULL OR p_decision NOT IN ('approved', 'rejected') THEN RAISE EXCEPTION 'Unsupported cancellation decision'; END IF;
  SELECT event_id INTO target_event_id FROM public.organizer_event_cancellation_requests
  WHERE id = p_request_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pending cancellation request not found'; END IF;
  UPDATE public.organizer_event_cancellation_requests
  SET status = p_decision, reviewed_by = auth.uid(), reviewed_at = NOW(),
      review_note = NULLIF(BTRIM(p_note), '')
  WHERE id = p_request_id;
  IF p_decision = 'approved' THEN
    PERFORM set_config('qpassa.event_status_write', 'on', TRUE);
    UPDATE public.events SET status = 'cancelled', updated_at = NOW() WHERE id = target_event_id;
    UPDATE public.tickets SET status = 'cancelled' WHERE event_id = target_event_id AND status = 'valid';
    INSERT INTO public.notifications(user_id, organizer_id, event_id, type, title, body)
    SELECT DISTINCT o.customer_id, e.organizer_id, e.id, 'event_cancelled',
      'Event cancelled', 'The organiser has cancelled this event. Contact the organiser if you have questions.'
    FROM public.orders o JOIN public.events e ON e.id = o.event_id
    WHERE o.event_id = target_event_id AND o.status = 'confirmed' AND o.customer_id IS NOT NULL;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_review_event_cancellation(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_event_cancellation(UUID, TEXT, TEXT) TO authenticated;

CREATE TABLE IF NOT EXISTS public.organizer_account_status_reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE CASCADE,
  reviewer_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  previous_status TEXT NOT NULL,
  new_status TEXT NOT NULL CHECK (new_status IN ('approved', 'suspended')),
  reason TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.organizer_account_status_reviews ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS organizer_account_status_reviews_admin_read ON public.organizer_account_status_reviews;
CREATE POLICY organizer_account_status_reviews_admin_read ON public.organizer_account_status_reviews
  FOR SELECT TO authenticated USING (public.is_platform_admin());
REVOKE ALL ON public.organizer_account_status_reviews FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organizer_account_status_reviews TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_organizer_account_status(
  p_organizer_id UUID,
  p_status TEXT,
  p_reason TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE previous TEXT;
BEGIN
  IF NOT public.is_platform_admin() THEN RAISE EXCEPTION 'Platform administrator access is required'; END IF;
  IF p_status IS NULL OR p_status NOT IN ('approved', 'suspended') THEN RAISE EXCEPTION 'Unsupported organizer account status'; END IF;
  IF NULLIF(BTRIM(p_reason), '') IS NULL THEN RAISE EXCEPTION 'A reason is required'; END IF;
  SELECT account_status INTO previous FROM public.organizers WHERE id = p_organizer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organizer not found'; END IF;
  UPDATE public.organizers SET account_status = p_status WHERE id = p_organizer_id;
  INSERT INTO public.organizer_account_status_reviews(organizer_id, reviewer_id, previous_status, new_status, reason)
  VALUES (p_organizer_id, auth.uid(), previous, p_status, BTRIM(p_reason));
END;
$$;
REVOKE ALL ON FUNCTION public.admin_set_organizer_account_status(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_organizer_account_status(UUID, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.qpassa_guard_event_cancellation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status
    AND NEW.status = 'cancelled'
    AND auth.uid() IS NOT NULL
    AND NOT public.is_platform_admin()
    AND COALESCE(current_setting('qpassa.event_status_write', TRUE), '') <> 'on'
    AND COALESCE(current_setting('qpassa.event_archive_write', TRUE), '') <> 'on' THEN
    RAISE EXCEPTION 'Submit an event cancellation request for administrator review';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS qpassa_events_cancellation_guard ON public.events;
CREATE TRIGGER qpassa_events_cancellation_guard
BEFORE UPDATE OF status ON public.events
FOR EACH ROW EXECUTE FUNCTION public.qpassa_guard_event_cancellation();

CREATE OR REPLACE FUNCTION public.organizer_remove_event(p_event_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE event_organizer_id UUID;
BEGIN
  SELECT e.organizer_id INTO event_organizer_id FROM public.events e WHERE e.id = p_event_id FOR UPDATE;
  IF NOT FOUND OR NOT (public.qpassa_is_approved_organizer_owner(event_organizer_id) OR public.is_platform_admin()) THEN
    RAISE EXCEPTION 'You are not authorized to remove this event';
  END IF;
  IF EXISTS (SELECT 1 FROM public.orders o WHERE o.event_id = p_event_id) THEN
    RAISE EXCEPTION 'This event has reservation history. Submit a cancellation request for administrator review.';
  END IF;
  PERFORM set_config('qpassa.event_archive_write', 'on', TRUE);
  UPDATE public.events SET deleted_at = NOW(), status = 'cancelled', updated_at = NOW()
  WHERE id = p_event_id AND deleted_at IS NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.organizer_remove_event(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.organizer_remove_event(UUID) TO authenticated;

-- Do not allow clients to remove account profiles directly. Account closure
-- starts with a request so the legal retention review can be applied.
DROP POLICY IF EXISTS profiles_self_or_admin_delete ON public.profiles;
DROP POLICY IF EXISTS profiles_self_delete ON public.profiles;
REVOKE DELETE ON public.profiles FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.qpassa_enforce_free_mvp_platform_settings()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.card_payments_enabled := FALSE;
  NEW.mobile_money_enabled := FALSE;
  NEW.refund_requests_enabled := FALSE;
  NEW.max_tickets_per_order := 1;
  NEW.service_fee_percent := 0;
  NEW.service_fee_consumable_percent := 0;
  NEW.service_fee_table_percent := 0;
  NEW.service_fee_free_percent := 0;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS qpassa_free_mvp_platform_settings ON public.platform_settings;
CREATE TRIGGER qpassa_free_mvp_platform_settings
BEFORE INSERT OR UPDATE ON public.platform_settings
FOR EACH ROW EXECUTE FUNCTION public.qpassa_enforce_free_mvp_platform_settings();

UPDATE public.platform_settings
SET card_payments_enabled = FALSE,
    mobile_money_enabled = FALSE,
    refund_requests_enabled = FALSE,
    max_tickets_per_order = 1,
    service_fee_percent = 0,
    service_fee_consumable_percent = 0,
    service_fee_table_percent = 0,
    service_fee_free_percent = 0
WHERE id = TRUE;

CREATE TABLE IF NOT EXISTS public.account_age_attestations (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  confirmed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  source TEXT NOT NULL DEFAULT 'free_reservation'
    CHECK (source IN ('free_reservation'))
);
ALTER TABLE public.account_age_attestations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.account_age_attestations FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_my_18_plus_attestation()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in to confirm age eligibility'; END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = auth.uid() AND email_confirmed_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Confirm your account email before reserving a ticket';
  END IF;
  INSERT INTO public.account_age_attestations(user_id, confirmed_at, source)
  VALUES (auth.uid(), NOW(), 'free_reservation')
  ON CONFLICT (user_id) DO UPDATE SET confirmed_at = NOW(), source = EXCLUDED.source;
END;
$$;
REVOKE ALL ON FUNCTION public.record_my_18_plus_attestation() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_my_18_plus_attestation() TO authenticated;

CREATE OR REPLACE FUNCTION public.qpassa_require_age_attestation_for_free_order()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF COALESCE(NEW.total, 0) = 0 AND NEW.customer_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM public.account_age_attestations a WHERE a.user_id = NEW.customer_id) THEN
    RAISE EXCEPTION 'Confirm that you are at least 18 years old before reserving a free ticket';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS qpassa_free_order_requires_age_attestation ON public.orders;
CREATE TRIGGER qpassa_free_order_requires_age_attestation
BEFORE INSERT ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.qpassa_require_age_attestation_for_free_order();

-- Keep an attendee's event and tier labels readable in their order history
-- after an event is cancelled, unpublished, or archived.
DROP POLICY IF EXISTS events_public_or_owner_read ON public.events;
CREATE POLICY events_public_or_owner_read ON public.events
  FOR SELECT TO anon, authenticated
  USING (
    (status = 'published' AND deleted_at IS NULL)
    OR public.qpassa_is_approved_organizer_owner(organizer_id)
    OR public.is_platform_admin()
    OR EXISTS (SELECT 1 FROM public.orders o WHERE o.event_id = events.id AND o.customer_id = auth.uid())
  );

DROP POLICY IF EXISTS ticket_tiers_public_or_owner_read ON public.ticket_tiers;
CREATE POLICY ticket_tiers_public_or_owner_read ON public.ticket_tiers
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
      AND e.status = 'published' AND e.deleted_at IS NULL)
    OR EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id
      AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin()))
    OR EXISTS (
      SELECT 1 FROM public.order_items oi JOIN public.orders o ON o.id = oi.order_id
      WHERE oi.ticket_tier_id = ticket_tiers.id AND o.customer_id = auth.uid()
    )
  );
