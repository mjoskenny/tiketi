-- QPassa Phase 3 governance RPCs.
-- Prepared backend contract for the Platform Admin dashboard. Do not apply to
-- production as part of this coding task; deploy through the normal migration process.

-- Central organizer authorization helpers also require the workspace to be
-- approved. This prevents a pending/reapplication account from reaching
-- organizer data through direct PostgREST calls.
CREATE OR REPLACE FUNCTION public.is_organizer_member(target_organizer_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.organizers o
    JOIN public.organizer_members m ON m.organizer_id = o.id
    WHERE o.id = target_organizer_id
      AND o.account_status = 'approved'
      AND m.user_id = auth.uid()
      AND m.status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.has_organizer_permission(target_organizer_id UUID, permission_key TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_platform_admin()
  OR EXISTS (
    SELECT 1
    FROM public.organizers o
    LEFT JOIN public.organizer_members m
      ON m.organizer_id = o.id AND m.user_id = auth.uid() AND m.status = 'active'
    LEFT JOIN public.organizer_roles r ON r.id = m.role_id
    WHERE o.id = target_organizer_id
      AND o.account_status = 'approved'
      AND (
        o.user_id = auth.uid()
        OR (m.id IS NOT NULL AND (
          COALESCE((r.permissions ->> 'all')::BOOLEAN, FALSE)
          OR COALESCE((r.permissions ->> permission_key)::BOOLEAN, FALSE)
        ))
      )
  );
$$;

REVOKE ALL ON FUNCTION public.is_organizer_member(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_organizer_member(UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.has_organizer_permission(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_organizer_permission(UUID, TEXT) TO authenticated;

-- Replace legacy owner policies that bypassed account_status checks. Public
-- event/profile reads and attendee-owned order access remain unchanged.
DROP POLICY IF EXISTS "organizers_owner" ON public.organizers;
CREATE POLICY "organizers_owner" ON public.organizers FOR ALL TO authenticated
USING (user_id = auth.uid() AND account_status = 'approved')
WITH CHECK (user_id = auth.uid() AND account_status = 'approved');

DROP POLICY IF EXISTS "organizers_admin_manage" ON public.organizers;
CREATE POLICY "organizers_admin_manage" ON public.organizers FOR ALL TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());

DROP POLICY IF EXISTS "events_organizer" ON public.events;
CREATE POLICY "events_organizer" ON public.events FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'events'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'events'));

DROP POLICY IF EXISTS "ticket_tiers_organizer" ON public.ticket_tiers;
CREATE POLICY "ticket_tiers_organizer" ON public.ticket_tiers FOR ALL TO authenticated
USING (EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id AND public.has_organizer_permission(e.organizer_id, 'events')))
WITH CHECK (EXISTS (SELECT 1 FROM public.events e WHERE e.id = ticket_tiers.event_id AND public.has_organizer_permission(e.organizer_id, 'events')));

DROP POLICY IF EXISTS "members_organizer" ON public.organizer_members;
CREATE POLICY "members_organizer" ON public.organizer_members FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'members'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'members'));

DROP POLICY IF EXISTS "subs_organizer" ON public.subscriptions;
CREATE POLICY "subs_organizer" ON public.subscriptions FOR ALL TO authenticated
USING (public.is_platform_admin() OR EXISTS (SELECT 1 FROM public.organizers o WHERE o.id = subscriptions.organizer_id AND o.user_id = auth.uid() AND o.account_status = 'approved'))
WITH CHECK (public.is_platform_admin() OR EXISTS (SELECT 1 FROM public.organizers o WHERE o.id = subscriptions.organizer_id AND o.user_id = auth.uid() AND o.account_status = 'approved'));

DROP POLICY IF EXISTS "orders_organizer" ON public.orders;
CREATE POLICY "orders_organizer" ON public.orders FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'orders'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'orders'));

DROP POLICY IF EXISTS "customers_organizer" ON public.customers;
CREATE POLICY "customers_organizer" ON public.customers FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'customers'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'customers'));

DROP POLICY IF EXISTS "order_items_organizer" ON public.order_items;
CREATE POLICY "order_items_organizer" ON public.order_items FOR ALL TO authenticated
USING (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND public.has_organizer_permission(o.organizer_id, 'orders')))
WITH CHECK (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND public.has_organizer_permission(o.organizer_id, 'orders')));

DROP POLICY IF EXISTS "tickets_organizer" ON public.tickets;
CREATE POLICY "tickets_organizer" ON public.tickets FOR ALL TO authenticated
USING (EXISTS (SELECT 1 FROM public.events e WHERE e.id = tickets.event_id AND public.has_organizer_permission(e.organizer_id, 'checkin')))
WITH CHECK (EXISTS (SELECT 1 FROM public.events e WHERE e.id = tickets.event_id AND public.has_organizer_permission(e.organizer_id, 'checkin')));

DROP POLICY IF EXISTS "transactions_organizer" ON public.transactions;
CREATE POLICY "transactions_organizer" ON public.transactions FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'transactions'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'transactions'));

DROP POLICY IF EXISTS "refund_requests_organizer_read" ON public.refund_requests;
CREATE POLICY "refund_requests_organizer_read" ON public.refund_requests FOR SELECT TO authenticated
USING (public.has_organizer_permission(organizer_id, 'orders'));
DROP POLICY IF EXISTS "refund_requests_organizer_update" ON public.refund_requests;
CREATE POLICY "refund_requests_organizer_update" ON public.refund_requests FOR UPDATE TO authenticated
USING (public.has_organizer_permission(organizer_id, 'orders'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'orders') AND status IN ('pending', 'approved', 'rejected', 'processed'));

DROP POLICY IF EXISTS "organizer_withdrawals_owner_read" ON public.organizer_withdrawals;
CREATE POLICY "organizer_withdrawals_owner_read" ON public.organizer_withdrawals FOR SELECT TO authenticated
USING (public.is_platform_admin() OR EXISTS (SELECT 1 FROM public.organizers o WHERE o.id = organizer_withdrawals.organizer_id AND o.user_id = auth.uid() AND o.account_status = 'approved'));

DROP POLICY IF EXISTS "agent_invites_owner_read" ON public.agent_invitations;
CREATE POLICY "agent_invites_owner_read" ON public.agent_invitations FOR SELECT TO authenticated
USING (user_id = auth.uid() OR public.has_organizer_permission(organizer_id, 'members'));
DROP POLICY IF EXISTS "agent_invites_owner_manage" ON public.agent_invitations;
CREATE POLICY "agent_invites_owner_manage" ON public.agent_invitations FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'members'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'members'));

DROP POLICY IF EXISTS "agent_assignments_owner_manage" ON public.agent_assignments;
CREATE POLICY "agent_assignments_owner_manage" ON public.agent_assignments FOR ALL TO authenticated
USING (public.has_organizer_permission(organizer_id, 'members'))
WITH CHECK (public.has_organizer_permission(organizer_id, 'members'));
DROP POLICY IF EXISTS "agent_sales_owner_read" ON public.agent_sales;
CREATE POLICY "agent_sales_owner_read" ON public.agent_sales FOR SELECT TO authenticated
USING (public.has_organizer_permission(organizer_id, 'orders'));
DROP POLICY IF EXISTS "commissions_owner_read" ON public.commissions;
CREATE POLICY "commissions_owner_read" ON public.commissions FOR SELECT TO authenticated
USING (public.has_organizer_permission(organizer_id, 'transactions'));

DROP POLICY IF EXISTS "organizer_followers_read" ON public.organizer_followers;
CREATE POLICY "organizer_followers_read" ON public.organizer_followers FOR SELECT TO authenticated
USING (auth.uid() = user_id OR public.is_approved_organizer(organizer_id) OR public.has_organizer_permission(organizer_id, 'followers'));

DROP POLICY IF EXISTS "notifications_own" ON public.notifications;
CREATE POLICY "notifications_own" ON public.notifications FOR SELECT TO authenticated
USING (auth.uid() = user_id OR (organizer_id IS NOT NULL AND public.is_approved_organizer(organizer_id)));
DROP POLICY IF EXISTS "notifications_mark_own" ON public.notifications;
CREATE POLICY "notifications_mark_own" ON public.notifications FOR UPDATE TO authenticated
USING (auth.uid() = user_id OR (organizer_id IS NOT NULL AND public.is_approved_organizer(organizer_id)))
WITH CHECK (auth.uid() = user_id OR (organizer_id IS NOT NULL AND public.is_approved_organizer(organizer_id)));

CREATE OR REPLACE FUNCTION public.review_organizer_application(
  p_application_id UUID,
  p_decision TEXT,
  p_reason TEXT DEFAULT NULL,
  p_internal_notes TEXT DEFAULT NULL
)
RETURNS public.organizer_applications
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  application_row public.organizer_applications%ROWTYPE;
  normalized_reason TEXT := NULLIF(BTRIM(COALESCE(p_reason, '')), '');
  normalized_notes TEXT := NULLIF(BTRIM(COALESCE(p_internal_notes, '')), '');
BEGIN
  PERFORM public.require_platform_permission('organizers.applications.review');
  IF p_decision NOT IN ('approved', 'rejected', 'changes_requested') THEN
    RAISE EXCEPTION 'Invalid application decision';
  END IF;
  IF p_decision IN ('rejected', 'changes_requested') AND normalized_reason IS NULL THEN
    RAISE EXCEPTION 'A reason is required';
  END IF;

  SELECT * INTO application_row
  FROM public.organizer_applications
  WHERE id = p_application_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Application not found'; END IF;
  IF application_row.status <> 'pending' THEN RAISE EXCEPTION 'Application is not pending'; END IF;

  IF p_decision = 'approved' THEN
    IF application_row.organizer_id IS NULL THEN
      INSERT INTO public.organizers (
        user_id, name, public_name, legal_name, organization_type,
        description, phone, city, country, address, website, logo_url,
        social_links, account_status
      ) VALUES (
        application_row.applicant_user_id, application_row.public_name,
        application_row.public_name, application_row.legal_name,
        application_row.organization_type, application_row.description,
        application_row.organization_phone, application_row.city,
        application_row.country, application_row.address,
        application_row.website, application_row.logo_url,
        application_row.social_links, 'approved'
      ) RETURNING id INTO application_row.organizer_id;

      UPDATE public.organizer_applications
      SET organizer_id = application_row.organizer_id
      WHERE id = application_row.id;
    ELSE
      UPDATE public.organizers
      SET account_status = 'approved',
          public_name = application_row.public_name,
          legal_name = COALESCE(application_row.legal_name, application_row.public_name),
          organization_type = application_row.organization_type,
          description = application_row.description,
          phone = application_row.organization_phone,
          country = application_row.country,
          city = application_row.city,
          address = application_row.address,
          logo_url = application_row.logo_url,
          website = application_row.website,
          social_links = application_row.social_links,
          reapplication_required_at = NULL
      WHERE id = application_row.organizer_id;
    END IF;
  END IF;

  UPDATE public.organizer_applications
  SET status = p_decision,
      reviewed_at = NOW(),
      reviewed_by = auth.uid(),
      rejection_reason = CASE WHEN p_decision IN ('rejected', 'changes_requested') THEN normalized_reason ELSE NULL END,
      internal_notes = normalized_notes,
      updated_at = NOW()
  WHERE id = application_row.id
  RETURNING * INTO application_row;

  INSERT INTO public.organizer_application_reviews (
    application_id, reviewer_id, action, previous_status, new_status,
    reason, internal_notes
  ) VALUES (
    application_row.id, auth.uid(), p_decision, 'pending', p_decision,
    normalized_reason, normalized_notes
  );

  PERFORM public.record_platform_audit_event(
    'organizer_application_' || p_decision, 'organizer_application',
    application_row.id::TEXT, application_row.organizer_id, NULL,
    jsonb_build_object('previous_status', 'pending', 'new_status', p_decision, 'reason', normalized_reason)
  );
  RETURN application_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.request_organizer_verification(p_organizer_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  organizer_row public.organizers%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO organizer_row
  FROM public.organizers
  WHERE id = p_organizer_id AND user_id = auth.uid()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Only the organization owner can request verification'; END IF;
  IF organizer_row.verification_status IN ('pending', 'pending_review') THEN
    RAISE EXCEPTION 'Verification is already awaiting review';
  END IF;
  IF organizer_row.verification_status = 'verified' OR organizer_row.verified THEN
    RAISE EXCEPTION 'This organization is already verified';
  END IF;

  PERFORM set_config('app.organizer_verification_change', 'allowed', TRUE);
  UPDATE public.organizers
  SET verified = FALSE, verification_status = 'pending_review',
      verification_requested_at = NOW(), verification_reviewed_at = NULL,
      verification_reviewed_by = NULL, verification_note = NULL
  WHERE id = p_organizer_id;
  PERFORM set_config('app.organizer_verification_change', '', TRUE);

  INSERT INTO public.organizer_verification_reviews (
    organizer_id, reviewer_id, action, previous_status, new_status
  ) VALUES (p_organizer_id, auth.uid(), 'submitted', organizer_row.verification_status, 'pending_review');
  RETURN TRUE;
END;
$$;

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
  normalized_note TEXT := NULLIF(BTRIM(COALESCE(p_note, '')), '');
  next_status TEXT;
BEGIN
  PERFORM public.require_platform_permission('organizers.verification.review');
  IF p_decision NOT IN ('approved', 'rejected', 'changes_requested') THEN
    RAISE EXCEPTION 'Invalid verification decision';
  END IF;
  IF p_decision IN ('rejected', 'changes_requested') AND normalized_note IS NULL THEN
    RAISE EXCEPTION 'A reason is required';
  END IF;

  SELECT * INTO organizer_row FROM public.organizers WHERE id = p_organizer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization not found'; END IF;
  IF organizer_row.verification_status NOT IN ('pending', 'pending_review') THEN
    RAISE EXCEPTION 'This verification request is no longer awaiting review';
  END IF;

  next_status := CASE p_decision
    WHEN 'approved' THEN 'verified'
    WHEN 'rejected' THEN 'rejected'
    ELSE 'changes_requested'
  END;
  PERFORM set_config('app.organizer_verification_change', 'allowed', TRUE);
  UPDATE public.organizers
  SET verified = p_decision = 'approved', verification_status = next_status,
      verification_reviewed_at = NOW(), verification_reviewed_by = auth.uid(),
      verification_note = normalized_note
  WHERE id = p_organizer_id;
  PERFORM set_config('app.organizer_verification_change', '', TRUE);

  INSERT INTO public.organizer_verification_reviews (
    organizer_id, reviewer_id, action, previous_status, new_status, reason
  ) VALUES (p_organizer_id, auth.uid(), p_decision, organizer_row.verification_status, next_status, normalized_note);
  PERFORM public.record_platform_audit_event(
    'organizer_verification_' || p_decision, 'organizer', p_organizer_id::TEXT,
    p_organizer_id, NULL,
    jsonb_build_object('previous_status', organizer_row.verification_status, 'new_status', next_status, 'reason', normalized_note)
  );
  RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.manage_organizer_verified_badge(
  p_organizer_id UUID,
  p_verified BOOLEAN,
  p_reason TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  organizer_row public.organizers%ROWTYPE;
  normalized_reason TEXT := NULLIF(BTRIM(COALESCE(p_reason, '')), '');
  next_status TEXT;
BEGIN
  PERFORM public.require_platform_permission('organizers.badges.manage');
  IF normalized_reason IS NULL THEN RAISE EXCEPTION 'A reason is required'; END IF;
  SELECT * INTO organizer_row FROM public.organizers WHERE id = p_organizer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization not found'; END IF;
  IF p_verified AND organizer_row.verification_status = 'verified' AND organizer_row.verified THEN
    RAISE EXCEPTION 'Organization already has a verified badge';
  END IF;
  IF NOT p_verified AND NOT organizer_row.verified THEN
    RAISE EXCEPTION 'Organization does not have a verified badge';
  END IF;

  next_status := CASE WHEN p_verified THEN 'verified' ELSE 'not_submitted' END;
  PERFORM set_config('app.organizer_verification_change', 'allowed', TRUE);
  UPDATE public.organizers
  SET verified = p_verified, verification_status = next_status,
      verification_reviewed_at = NOW(), verification_reviewed_by = auth.uid(),
      verification_note = normalized_reason
  WHERE id = p_organizer_id;
  PERFORM set_config('app.organizer_verification_change', '', TRUE);

  INSERT INTO public.organizer_verification_reviews (
    organizer_id, reviewer_id, action, previous_status, new_status, reason
  ) VALUES (
    p_organizer_id, auth.uid(), CASE WHEN p_verified THEN 'approved' ELSE 'revoked' END,
    organizer_row.verification_status, next_status, normalized_reason
  );
  PERFORM public.record_platform_audit_event(
    CASE WHEN p_verified THEN 'organizer_badge_granted' ELSE 'organizer_badge_revoked' END,
    'organizer', p_organizer_id::TEXT, p_organizer_id, NULL,
    jsonb_build_object('previous_status', organizer_row.verification_status, 'new_status', next_status, 'reason', normalized_reason)
  );
  RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.review_organizer_document(
  p_document_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  document_row public.organizer_documents%ROWTYPE;
  normalized_note TEXT := NULLIF(BTRIM(COALESCE(p_note, '')), '');
BEGIN
  PERFORM public.require_platform_permission('organizers.verification.review');
  IF p_status NOT IN ('accepted', 'changes_requested', 'rejected') THEN
    RAISE EXCEPTION 'Invalid document decision';
  END IF;
  IF p_status IN ('changes_requested', 'rejected') AND normalized_note IS NULL THEN
    RAISE EXCEPTION 'A reason is required';
  END IF;
  SELECT * INTO document_row FROM public.organizer_documents WHERE id = p_document_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization document not found'; END IF;

  UPDATE public.organizer_documents
  SET status = p_status, review_notes = normalized_note,
      reviewed_by = auth.uid(), reviewed_at = NOW()
  WHERE id = p_document_id;
  PERFORM public.record_platform_audit_event(
    'organizer_document_' || p_status, 'organizer_document', p_document_id::TEXT,
    document_row.organizer_id, NULL,
    jsonb_build_object('document_type', document_row.document_type, 'status', p_status, 'note', normalized_note)
  );
  RETURN TRUE;
END;
$$;

REVOKE ALL ON FUNCTION public.review_organizer_application(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_organizer_application(UUID, TEXT, TEXT, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.request_organizer_verification(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_organizer_verification(UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.review_organizer_verification(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_organizer_verification(UUID, TEXT, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.manage_organizer_verified_badge(UUID, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manage_organizer_verified_badge(UUID, BOOLEAN, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.review_organizer_document(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_organizer_document(UUID, TEXT, TEXT) TO authenticated;