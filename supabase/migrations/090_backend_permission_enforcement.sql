-- QPassa Phase 2: enforce platform permissions in privileged database operations.
-- Additive and reversible through RPC replacement. Existing data is preserved.

CREATE OR REPLACE FUNCTION public.require_platform_permission(p_permission_key TEXT)
RETURNS VOID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.has_platform_permission(p_permission_key) THEN
    RAISE EXCEPTION 'Permission denied: %', p_permission_key;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.require_platform_permission(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.require_platform_permission(TEXT) TO authenticated;

-- Platform settings: separate view/manage permissions and remove broad admin writes.
DROP POLICY IF EXISTS "platform_admins_manage_platform_settings" ON public.platform_settings;
DROP POLICY IF EXISTS "platform_settings_select_authorized" ON public.platform_settings;
DROP POLICY IF EXISTS "platform_settings_insert_authorized" ON public.platform_settings;
DROP POLICY IF EXISTS "platform_settings_update_authorized" ON public.platform_settings;

CREATE POLICY "platform_settings_select_authorized" ON public.platform_settings
FOR SELECT TO authenticated
USING (
  public.has_platform_permission('platform.settings.view')
  OR public.has_platform_permission('platform.settings.manage')
);

CREATE POLICY "platform_settings_insert_authorized" ON public.platform_settings
FOR INSERT TO authenticated
WITH CHECK (public.has_platform_permission('platform.settings.manage'));

CREATE POLICY "platform_settings_update_authorized" ON public.platform_settings
FOR UPDATE TO authenticated
USING (public.has_platform_permission('platform.settings.manage'))
WITH CHECK (public.has_platform_permission('platform.settings.manage'));

-- Event moderation and administration.
CREATE OR REPLACE FUNCTION public.admin_set_event_status(p_event_id UUID, p_status TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  event_row public.events%ROWTYPE;
BEGIN
  IF p_status IN ('cancelled') THEN
    PERFORM public.require_platform_permission('events.suspend');
  ELSE
    PERFORM public.require_platform_permission('events.moderate');
  END IF;

  IF p_status NOT IN ('draft', 'published', 'cancelled', 'completed') THEN
    RAISE EXCEPTION 'Invalid event status';
  END IF;

  SELECT * INTO event_row FROM public.events WHERE id = p_event_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Event not found'; END IF;

  UPDATE public.events SET status = p_status WHERE id = event_row.id;

  PERFORM public.record_platform_audit_event(
    'event_status_changed', 'event', p_event_id::TEXT, event_row.organizer_id, p_event_id,
    jsonb_build_object('previous_status', event_row.status, 'new_status', p_status)
  );
  RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_create_event(
  p_organizer_id UUID,
  p_title TEXT,
  p_description TEXT,
  p_category TEXT,
  p_date DATE,
  p_time TIME,
  p_end_time TIME,
  p_venue TEXT,
  p_city TEXT,
  p_capacity INTEGER
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  created_event_id UUID;
BEGIN
  PERFORM public.require_platform_permission('events.moderate');

  IF NOT EXISTS (SELECT 1 FROM public.organizers WHERE id = p_organizer_id) THEN
    RAISE EXCEPTION 'Select an existing organizer';
  END IF;
  IF NULLIF(BTRIM(COALESCE(p_title, '')), '') IS NULL THEN RAISE EXCEPTION 'Event title is required'; END IF;
  IF NULLIF(BTRIM(COALESCE(p_venue, '')), '') IS NULL THEN RAISE EXCEPTION 'Venue is required'; END IF;
  IF p_date IS NULL OR p_time IS NULL THEN RAISE EXCEPTION 'Event date and time are required'; END IF;
  IF p_end_time IS NOT NULL AND p_end_time <= p_time THEN RAISE EXCEPTION 'Event end time must be later than start time'; END IF;
  IF p_capacity IS NULL OR p_capacity < 1 THEN RAISE EXCEPTION 'Capacity must be a positive whole number'; END IF;

  INSERT INTO public.events (
    organizer_id, title, description, category, date, time, end_time,
    venue, city, capacity, status, is_featured
  ) VALUES (
    p_organizer_id, BTRIM(p_title), NULLIF(BTRIM(COALESCE(p_description, '')), ''),
    COALESCE(NULLIF(BTRIM(COALESCE(p_category, '')), ''), 'Other'), p_date, p_time, p_end_time,
    BTRIM(p_venue), COALESCE(NULLIF(BTRIM(COALESCE(p_city, '')), ''), 'Bujumbura'),
    p_capacity, 'draft', FALSE
  ) RETURNING id INTO created_event_id;

  PERFORM public.record_platform_audit_event(
    'admin_event_created', 'event', created_event_id::TEXT, p_organizer_id, created_event_id,
    jsonb_build_object('title', BTRIM(p_title), 'capacity', p_capacity)
  );
  RETURN created_event_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_event_details(
  p_event_id UUID,
  p_organizer_id UUID,
  p_title TEXT,
  p_description TEXT,
  p_category TEXT,
  p_date DATE,
  p_time TIME,
  p_end_time TIME,
  p_venue TEXT,
  p_city TEXT,
  p_capacity INTEGER
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  event_row public.events%ROWTYPE;
  already_sold INTEGER := 0;
BEGIN
  PERFORM public.require_platform_permission('events.moderate');

  SELECT * INTO event_row FROM public.events WHERE id = p_event_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Event not found'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.organizers WHERE id = p_organizer_id) THEN
    RAISE EXCEPTION 'Select an existing organizer';
  END IF;
  IF NULLIF(BTRIM(COALESCE(p_title, '')), '') IS NULL THEN RAISE EXCEPTION 'Event title is required'; END IF;
  IF NULLIF(BTRIM(COALESCE(p_venue, '')), '') IS NULL THEN RAISE EXCEPTION 'Venue is required'; END IF;
  IF p_date IS NULL OR p_time IS NULL THEN RAISE EXCEPTION 'Event date and time are required'; END IF;
  IF p_end_time IS NOT NULL AND p_end_time <= p_time THEN RAISE EXCEPTION 'Event end time must be later than start time'; END IF;
  IF p_capacity IS NULL OR p_capacity < 1 THEN RAISE EXCEPTION 'Capacity must be a positive whole number'; END IF;

  SELECT COALESCE(SUM(sold), 0)::INTEGER INTO already_sold
  FROM public.ticket_tiers WHERE event_id = p_event_id;
  IF p_capacity < already_sold THEN RAISE EXCEPTION 'Capacity cannot be lower than the % tickets already sold', already_sold; END IF;

  UPDATE public.events SET
    organizer_id = p_organizer_id,
    title = BTRIM(p_title),
    description = NULLIF(BTRIM(COALESCE(p_description, '')), ''),
    category = COALESCE(NULLIF(BTRIM(COALESCE(p_category, '')), ''), 'Other'),
    date = p_date,
    time = p_time,
    end_time = p_end_time,
    venue = BTRIM(p_venue),
    city = COALESCE(NULLIF(BTRIM(COALESCE(p_city, '')), ''), 'Bujumbura'),
    capacity = p_capacity,
    updated_at = NOW()
  WHERE id = p_event_id;

  PERFORM public.record_platform_audit_event(
    'admin_event_updated', 'event', p_event_id::TEXT, p_organizer_id, p_event_id,
    jsonb_build_object('title', BTRIM(p_title), 'capacity', p_capacity)
  );
  RETURN TRUE;
END;
$$;

-- Ticket refund operations.
CREATE OR REPLACE FUNCTION public.admin_review_ticket_refund(
  p_request_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  request_row public.refund_requests%ROWTYPE;
  normalized_note TEXT := NULLIF(BTRIM(COALESCE(p_note, '')), '');
BEGIN
  PERFORM public.require_platform_permission('orders.support');
  IF p_status NOT IN ('approved', 'rejected', 'processed') THEN
    RAISE EXCEPTION 'Choose approved, rejected, or processed';
  END IF;

  SELECT * INTO request_row FROM public.refund_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund request not found'; END IF;
  IF request_row.status = 'pending' AND p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Review the request before marking a refund processed';
  END IF;
  IF request_row.status = 'approved' AND p_status <> 'processed' THEN
    RAISE EXCEPTION 'An approved refund can only be marked processed';
  END IF;
  IF request_row.status NOT IN ('pending', 'approved') THEN
    RAISE EXCEPTION 'This refund request has already been finalized';
  END IF;
  IF p_status IN ('rejected', 'processed') AND normalized_note IS NULL THEN
    RAISE EXCEPTION 'Add a note explaining the refund decision or payment reference';
  END IF;

  UPDATE public.refund_requests
  SET status = p_status,
      organizer_note = normalized_note,
      reviewed_by = auth.uid(),
      reviewed_at = NOW(),
      updated_at = NOW()
  WHERE id = request_row.id;

  PERFORM public.record_platform_audit_event(
    'refund_request_reviewed', 'refund_request', p_request_id::TEXT,
    request_row.organizer_id, request_row.event_id,
    jsonb_build_object('previous_status', request_row.status, 'new_status', p_status, 'note', normalized_note)
  );

  INSERT INTO public.notifications (user_id, type, title, body, ticket_id)
  VALUES (
    request_row.customer_id,
    'payment',
    CASE WHEN p_status = 'approved' THEN 'Refund request approved'
         WHEN p_status = 'processed' THEN 'Refund processed'
         ELSE 'Refund request declined' END,
    CASE WHEN p_status = 'approved' THEN 'Your refund request was approved and is awaiting payment processing.'
         WHEN p_status = 'processed' THEN 'Your refund has been processed. ' || normalized_note
         ELSE normalized_note END,
    request_row.ticket_id
  );
  RETURN TRUE;
END;
$$;

-- Organizer withdrawal reviews require a dedicated finance permission.
CREATE OR REPLACE FUNCTION public.review_organizer_withdrawal(
  p_withdrawal_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  withdrawal_row public.organizer_withdrawals%ROWTYPE;
  transaction_status TEXT;
BEGIN
  PERFORM public.require_platform_permission('finance.withdrawals.review');
  IF p_status NOT IN ('processing', 'paid', 'rejected') THEN
    RAISE EXCEPTION 'Choose processing, paid, or rejected';
  END IF;

  SELECT * INTO withdrawal_row FROM public.organizer_withdrawals WHERE id = p_withdrawal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  IF withdrawal_row.status IN ('paid', 'rejected', 'cancelled') THEN
    RAISE EXCEPTION 'This withdrawal has already been finalized';
  END IF;

  transaction_status := CASE WHEN p_status = 'paid' THEN 'completed' WHEN p_status = 'rejected' THEN 'failed' ELSE 'pending' END;
  UPDATE public.organizer_withdrawals
  SET status = p_status,
      note = NULLIF(TRIM(COALESCE(p_note, '')), ''),
      processed_at = CASE WHEN p_status IN ('paid', 'rejected') THEN NOW() ELSE NULL END,
      processed_by = auth.uid()
  WHERE id = withdrawal_row.id;

  UPDATE public.transactions
  SET status = transaction_status
  WHERE organizer_withdrawal_id = withdrawal_row.id AND type = 'payout';

  PERFORM public.record_platform_audit_event(
    'organizer_withdrawal_reviewed', 'organizer_withdrawal', p_withdrawal_id::TEXT,
    withdrawal_row.organizer_id, NULL,
    jsonb_build_object('previous_status', withdrawal_row.status, 'new_status', p_status, 'note', NULLIF(TRIM(COALESCE(p_note, '')), ''))
  );
  RETURN TRUE;
END;
$$;

-- Verification decisions are explicitly platform-admin-only and auditable.
CREATE OR REPLACE FUNCTION public.review_organizer_verification(
  p_organizer_id UUID,
  p_decision TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  organizer_row public.organizers%ROWTYPE;
  normalized_note TEXT;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Platform administrator access required';
  END IF;
  IF p_decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Choose approved or rejected';
  END IF;

  SELECT * INTO organizer_row FROM public.organizers WHERE id = p_organizer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organizer not found'; END IF;
  IF organizer_row.verification_status <> 'pending' AND organizer_row.verification_status <> 'pending_review' THEN
    RAISE EXCEPTION 'This verification request is no longer awaiting review';
  END IF;

  normalized_note := NULLIF(BTRIM(COALESCE(p_note, '')), '');
  IF p_decision = 'rejected' AND normalized_note IS NULL THEN
    normalized_note := 'Your verification request was not approved. Please update your organizer profile and submit a new request.';
  END IF;

  PERFORM set_config('app.organizer_verification_change', 'allowed', TRUE);
  UPDATE public.organizers
  SET verified = p_decision = 'approved',
      verification_status = CASE WHEN p_decision = 'approved' THEN 'verified' ELSE 'not_submitted' END,
      verification_reviewed_at = NOW(),
      verification_reviewed_by = auth.uid(),
      verification_note = normalized_note
  WHERE id = organizer_row.id;

  PERFORM set_config('app.organizer_verification_change', '', TRUE);

  PERFORM public.record_platform_audit_event(
    'organizer_verification_reviewed', 'organizer', p_organizer_id::TEXT,
    p_organizer_id, NULL,
    jsonb_build_object('previous_status', organizer_row.verification_status, 'decision', p_decision, 'note', normalized_note)
  );
  RETURN TRUE;
END;
$$;

-- Restrict execution grants on privileged replacements.
REVOKE ALL ON FUNCTION public.admin_set_event_status(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_set_event_status(UUID, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_create_event(UUID, TEXT, TEXT, TEXT, DATE, TIME, TIME, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_create_event(UUID, TEXT, TEXT, TEXT, DATE, TIME, TIME, TEXT, TEXT, INTEGER) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_update_event_details(UUID, UUID, TEXT, TEXT, TEXT, DATE, TIME, TIME, TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_update_event_details(UUID, UUID, TEXT, TEXT, TEXT, DATE, TIME, TIME, TEXT, TEXT, INTEGER) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_review_ticket_refund(UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_review_ticket_refund(UUID, TEXT, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.review_organizer_withdrawal(UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_organizer_withdrawal(UUID, TEXT, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.review_organizer_verification(UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_organizer_verification(UUID, TEXT, TEXT) TO authenticated;
