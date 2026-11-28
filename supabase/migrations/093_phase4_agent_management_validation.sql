-- QPassa Phase 4: secure agent access, sales, validation, and commission lifecycle.
-- Additive: preserves existing assignments, invitations, sales, tickets, commissions,
-- withdrawals, and validation history. Apply only through the normal migration process.

-- Keep authorization on event-specific assignments, not the global profile role.
ALTER TABLE public.agent_assignments
  ADD COLUMN IF NOT EXISTS can_sell BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS can_validate BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE public.agent_invitations
  ALTER COLUMN user_id DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS invite_email TEXT,
  ADD COLUMN IF NOT EXISTS token_hash TEXT,
  ADD COLUMN IF NOT EXISTS event_id UUID REFERENCES public.events(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS ticket_tier_ids UUID[] NOT NULL DEFAULT '{}'::UUID[],
  ADD COLUMN IF NOT EXISTS can_sell BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS can_validate BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS commission_rate NUMERIC(5,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS ticket_limit INTEGER,
  ADD COLUMN IF NOT EXISTS sales_limit INTEGER;

UPDATE public.agent_invitations i
SET invite_email = lower(p.email)
FROM public.profiles p
WHERE i.user_id = p.id AND i.invite_email IS NULL;

ALTER TABLE public.agent_invitations
  DROP CONSTRAINT IF EXISTS agent_invitations_status_check;
ALTER TABLE public.agent_invitations
  ADD CONSTRAINT agent_invitations_status_check
  CHECK (status IN ('pending', 'accepted', 'declined', 'expired', 'cancelled', 'revoked'));

CREATE UNIQUE INDEX IF NOT EXISTS agent_invitations_one_pending_email
  ON public.agent_invitations (organizer_id, lower(invite_email))
  WHERE status = 'pending' AND invite_email IS NOT NULL;
CREATE INDEX IF NOT EXISTS agent_invitations_token_hash_idx
  ON public.agent_invitations (token_hash) WHERE token_hash IS NOT NULL;

-- Retry key on the existing sale record (not a parallel order/financial table).
ALTER TABLE public.agent_sales
  ADD COLUMN IF NOT EXISTS client_request_id UUID,
  ADD COLUMN IF NOT EXISTS commission_rate_snapshot NUMERIC(5,2);
CREATE UNIQUE INDEX IF NOT EXISTS agent_sales_client_request_id_unique
  ON public.agent_sales (agent_user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;
UPDATE public.agent_sales s
SET commission_rate_snapshot = a.commission_rate
FROM public.agent_assignments a
WHERE s.assignment_id = a.id
  AND s.status = 'awaiting_payment'
  AND s.commission_rate_snapshot IS NULL;

ALTER TABLE public.commission_ledger
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS commission_ledger_idempotency_key_unique
  ON public.commission_ledger (idempotency_key)
  WHERE idempotency_key IS NOT NULL;

-- Unlike has_organizer_permission(), this helper intentionally does not grant
-- platform administrators organizer agent-management powers by default.
CREATE OR REPLACE FUNCTION public.can_manage_organizer_agents(p_organizer_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = p_organizer_id
      AND o.account_status = 'approved'
      AND (
        o.user_id = auth.uid()
        OR EXISTS (
          SELECT 1
          FROM public.organizer_members m
          LEFT JOIN public.organizer_roles r ON r.id = m.role_id
          WHERE m.organizer_id = o.id
            AND m.user_id = auth.uid()
            AND m.status = 'active'
            AND (
              COALESCE((r.permissions ->> 'all')::BOOLEAN, FALSE)
              OR COALESCE((r.permissions ->> 'members')::BOOLEAN, FALSE)
              OR COALESCE((r.permissions ->> 'agents')::BOOLEAN, FALSE)
            )
        )
      )
  );
$$;
REVOKE ALL ON FUNCTION public.can_manage_organizer_agents(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_organizer_agents(UUID) TO authenticated;

-- Operational audit only; financial history remains in the existing sales,
-- commissions, and ledger tables.
CREATE TABLE IF NOT EXISTS public.agent_access_audit (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE RESTRICT,
  invitation_id UUID REFERENCES public.agent_invitations(id) ON DELETE SET NULL,
  assignment_id UUID REFERENCES public.agent_assignments(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.agent_access_audit ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "agent_access_audit_organizer_read" ON public.agent_access_audit;
CREATE POLICY "agent_access_audit_organizer_read"
ON public.agent_access_audit FOR SELECT TO authenticated
USING (public.can_manage_organizer_agents(organizer_id));

-- Explicit membership deactivation revokes all current event grants immediately.
CREATE OR REPLACE FUNCTION public.revoke_agent_assignments_on_member_deactivation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF OLD.status = 'active' AND NEW.status NOT IN ('active', 'pending') THEN
    UPDATE public.agent_assignments
    SET status = 'revoked', updated_at = NOW()
    WHERE organizer_id = NEW.organizer_id AND user_id = NEW.user_id AND status = 'active';
    INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, action, metadata)
    VALUES (auth.uid(), NEW.organizer_id, 'agent_access_revoked_with_membership',
      jsonb_build_object('user_id', NEW.user_id, 'membership_status', NEW.status));
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS revoke_agent_assignments_on_member_deactivation_trigger ON public.organizer_members;
CREATE TRIGGER revoke_agent_assignments_on_member_deactivation_trigger
AFTER UPDATE OF status ON public.organizer_members
FOR EACH ROW EXECUTE FUNCTION public.revoke_agent_assignments_on_member_deactivation();
REVOKE ALL ON FUNCTION public.revoke_agent_assignments_on_member_deactivation() FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.ticket_validation_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  organizer_id UUID REFERENCES public.organizers(id) ON DELETE SET NULL,
  event_id UUID REFERENCES public.events(id) ON DELETE SET NULL,
  ticket_id UUID REFERENCES public.tickets(id) ON DELETE SET NULL,
  outcome TEXT NOT NULL CHECK (outcome IN ('valid', 'already_used', 'invalid', 'wrong_event', 'ineligible')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS ticket_validation_attempts_event_created_idx
  ON public.ticket_validation_attempts (event_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ticket_validation_attempts_actor_created_idx
  ON public.ticket_validation_attempts (actor_user_id, created_at DESC);
ALTER TABLE public.ticket_validation_attempts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "ticket_validation_attempts_agent_read" ON public.ticket_validation_attempts;
CREATE POLICY "ticket_validation_attempts_agent_read"
ON public.ticket_validation_attempts FOR SELECT TO authenticated
USING (
  actor_user_id = auth.uid()
  OR (event_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.events e
    WHERE e.id = ticket_validation_attempts.event_id
      AND public.has_organizer_permission(e.organizer_id, 'checkin')
  ))
);

-- Invitations and assignments are read through RLS; mutations happen only in
-- checked SECURITY DEFINER RPCs so direct PostgREST writes cannot self-grant access.
DROP POLICY IF EXISTS "agent_invites_owner_manage" ON public.agent_invitations;
DROP POLICY IF EXISTS "agent_invites_recipient_read" ON public.agent_invitations;
DROP POLICY IF EXISTS "agent_invites_owner_read" ON public.agent_invitations;
CREATE POLICY "agent_invites_scoped_read" ON public.agent_invitations
FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.can_manage_organizer_agents(organizer_id)
);
REVOKE SELECT ON TABLE public.agent_invitations FROM PUBLIC, anon, authenticated;
GRANT SELECT (
  id, organizer_id, user_id, invited_by, status, message, expires_at,
  created_at, accepted_at, declined_at, cancelled_at, invite_email, event_id,
  ticket_tier_ids, can_sell, can_validate, commission_rate, ticket_limit, sales_limit
) ON TABLE public.agent_invitations TO authenticated;
DROP POLICY IF EXISTS "agent_assignments_agent_read" ON public.agent_assignments;
DROP POLICY IF EXISTS "agent_assignments_owner_manage" ON public.agent_assignments;
CREATE POLICY "agent_assignments_scoped_read" ON public.agent_assignments
FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.can_manage_organizer_agents(organizer_id)
);

CREATE OR REPLACE FUNCTION public.create_agent_invitation(
  p_organizer_id UUID,
  p_email TEXT,
  p_event_id UUID DEFAULT NULL,
  p_ticket_tier_ids UUID[] DEFAULT '{}'::UUID[],
  p_can_sell BOOLEAN DEFAULT TRUE,
  p_can_validate BOOLEAN DEFAULT FALSE,
  p_commission_rate NUMERIC DEFAULT 0,
  p_ticket_limit INTEGER DEFAULT NULL,
  p_sales_limit INTEGER DEFAULT NULL,
  p_message TEXT DEFAULT NULL
)
RETURNS TABLE (invitation_id UUID, invitation_token TEXT, invited_email TEXT, organizer_name TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  normalized_email TEXT := lower(NULLIF(btrim(p_email), ''));
  target_user UUID;
  role_id UUID;
  member_row public.organizer_members%ROWTYPE;
  invitation_row public.agent_invitations%ROWTYPE;
  raw_token TEXT;
  new_invitation_id UUID;
  org_name TEXT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.can_manage_organizer_agents(p_organizer_id) THEN
    RAISE EXCEPTION 'Agent management permission required';
  END IF;
  IF normalized_email IS NULL OR normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
    RAISE EXCEPTION 'A valid invitation email is required';
  END IF;
  IF p_commission_rate IS NULL OR p_commission_rate < 0 OR p_commission_rate > 100 THEN
    RAISE EXCEPTION 'Invalid commission rate';
  END IF;
  IF p_ticket_limit IS NOT NULL AND p_ticket_limit < 0 OR p_sales_limit IS NOT NULL AND p_sales_limit < 0 THEN
    RAISE EXCEPTION 'Limits cannot be negative';
  END IF;
  IF p_event_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.events WHERE id = p_event_id AND organizer_id = p_organizer_id
  ) THEN RAISE EXCEPTION 'Event does not belong to this organization'; END IF;
  IF p_event_id IS NULL AND cardinality(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) > 0 THEN
    RAISE EXCEPTION 'Ticket tiers require an event assignment';
  END IF;
  IF p_event_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM unnest(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) AS tier_id
    WHERE NOT EXISTS (SELECT 1 FROM public.ticket_tiers t WHERE t.id = tier_id AND t.event_id = p_event_id)
  ) THEN RAISE EXCEPTION 'A selected ticket tier does not belong to this event'; END IF;
  IF EXISTS (SELECT 1 FROM auth.users u WHERE u.id = auth.uid() AND u.email_confirmed_at IS NULL) THEN
    RAISE EXCEPTION 'Verify your email before inviting agents';
  END IF;

  SELECT o.name INTO org_name FROM public.organizers o WHERE o.id = p_organizer_id;
  IF org_name IS NULL THEN RAISE EXCEPTION 'Organization not found'; END IF;
  SELECT p.id INTO target_user FROM public.profiles p WHERE lower(p.email) = normalized_email LIMIT 1;
  IF target_user = auth.uid() THEN RAISE EXCEPTION 'You cannot invite your own account as an agent'; END IF;

  -- Persist only a one-way hash. Two UUIDv4 values provide a 240+ bit random token.
  raw_token := replace(gen_random_uuid()::TEXT || gen_random_uuid()::TEXT, '-', '');
  SELECT * INTO invitation_row
  FROM public.agent_invitations i
  WHERE i.organizer_id = p_organizer_id
    AND lower(i.invite_email) = normalized_email
    AND i.status = 'pending'
  FOR UPDATE;

  IF invitation_row.id IS NOT NULL AND invitation_row.expires_at <= NOW() THEN
    UPDATE public.agent_invitations SET status = 'expired', token_hash = NULL WHERE id = invitation_row.id;
    invitation_row.id := NULL;
  END IF;

  IF invitation_row.id IS NOT NULL THEN
    UPDATE public.agent_invitations
    SET user_id = target_user,
        invited_by = auth.uid(),
        token_hash = encode(sha256(convert_to(raw_token, 'UTF8')), 'hex'),
        expires_at = NOW() + INTERVAL '7 days',
        event_id = p_event_id,
        ticket_tier_ids = COALESCE(p_ticket_tier_ids, '{}'::UUID[]),
        can_sell = COALESCE(p_can_sell, FALSE),
        can_validate = COALESCE(p_can_validate, FALSE),
        commission_rate = p_commission_rate,
        ticket_limit = p_ticket_limit,
        sales_limit = p_sales_limit,
        message = NULLIF(btrim(COALESCE(p_message, '')), '')
    WHERE id = invitation_row.id
    RETURNING id INTO new_invitation_id;
  ELSE
    INSERT INTO public.agent_invitations (
      organizer_id, user_id, invited_by, status, message, expires_at,
      invite_email, token_hash, event_id, ticket_tier_ids, can_sell,
      can_validate, commission_rate, ticket_limit, sales_limit
    ) VALUES (
      p_organizer_id, target_user, auth.uid(), 'pending',
      NULLIF(btrim(COALESCE(p_message, '')), ''), NOW() + INTERVAL '7 days',
      normalized_email, encode(sha256(convert_to(raw_token, 'UTF8')), 'hex'),
      p_event_id, COALESCE(p_ticket_tier_ids, '{}'::UUID[]),
      COALESCE(p_can_sell, FALSE), COALESCE(p_can_validate, FALSE),
      p_commission_rate, p_ticket_limit, p_sales_limit
    ) RETURNING id INTO new_invitation_id;
  END IF;

  IF target_user IS NOT NULL THEN
    SELECT r.id INTO role_id FROM public.organizer_roles r
    WHERE r.organizer_id = p_organizer_id AND lower(r.name) = 'agent' LIMIT 1;
    IF role_id IS NULL THEN
      INSERT INTO public.organizer_roles (organizer_id, name, permissions)
      VALUES (p_organizer_id, 'Agent', '{"sell": true}'::JSONB)
      RETURNING id INTO role_id;
    END IF;
    INSERT INTO public.organizer_members (organizer_id, user_id, role_id, status)
    VALUES (p_organizer_id, target_user, role_id, 'pending')
    ON CONFLICT (organizer_id, user_id) DO NOTHING;
    SELECT * INTO member_row FROM public.organizer_members
    WHERE organizer_id = p_organizer_id AND user_id = target_user;
    IF member_row.status NOT IN ('pending', 'active') THEN
      RAISE EXCEPTION 'This account has inactive organization membership';
    END IF;
    IF member_row.role_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.organizer_roles r WHERE r.id = member_row.role_id AND lower(r.name) = 'agent'
    ) THEN RAISE EXCEPTION 'This account already has a different organization role'; END IF;
  END IF;

  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, invitation_id, action, metadata)
  VALUES (auth.uid(), p_organizer_id, new_invitation_id, 'agent_invited',
    jsonb_build_object('email', normalized_email, 'event_id', p_event_id,
      'can_sell', p_can_sell, 'can_validate', p_can_validate));

  RETURN QUERY SELECT new_invitation_id, raw_token, normalized_email, org_name;
END;
$$;

CREATE OR REPLACE FUNCTION public.accept_agent_invitation_token(p_token TEXT)
RETURNS TABLE (accepted BOOLEAN, organizer_id UUID)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  invitation_row public.agent_invitations%ROWTYPE;
  invited_email_value TEXT;
  confirmed_at TIMESTAMPTZ;
  role_id UUID;
  member_row public.organizer_members%ROWTYPE;
  assignment_row public.agent_assignments%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NULLIF(p_token, '') IS NULL OR length(p_token) < 40 THEN RAISE EXCEPTION 'Invalid invitation token'; END IF;

  SELECT lower(u.email), u.email_confirmed_at INTO invited_email_value, confirmed_at
  FROM auth.users u WHERE u.id = auth.uid();
  IF invited_email_value IS NULL OR confirmed_at IS NULL THEN
    RAISE EXCEPTION 'Verify the invited email address before accepting this invitation';
  END IF;

  SELECT * INTO invitation_row
  FROM public.agent_invitations i
  WHERE i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invitation token is invalid or has already been used'; END IF;
  IF invitation_row.status <> 'pending' THEN RAISE EXCEPTION 'Invitation is no longer available'; END IF;
  IF invitation_row.expires_at <= NOW() THEN
    UPDATE public.agent_invitations SET status = 'expired', token_hash = NULL WHERE id = invitation_row.id;
    RETURN QUERY SELECT FALSE, NULL::UUID;
    RETURN;
  END IF;
  IF lower(invitation_row.invite_email) <> invited_email_value THEN
    RAISE EXCEPTION 'Sign in with the email address that received this invitation';
  END IF;
  IF invitation_row.user_id IS NOT NULL AND invitation_row.user_id <> auth.uid() THEN
    RAISE EXCEPTION 'Invitation is already linked to a different account';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = invitation_row.organizer_id AND o.account_status = 'approved'
  ) THEN RAISE EXCEPTION 'This organization is not currently approved'; END IF;

  -- The regular attendee account and normal Supabase email-confirmation process remain intact.
  INSERT INTO public.profiles (id, email, full_name, role)
  SELECT u.id, u.email, COALESCE(u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1)), 'customer'
  FROM auth.users u WHERE u.id = auth.uid()
  ON CONFLICT (id) DO NOTHING;

  SELECT r.id INTO role_id FROM public.organizer_roles r
  WHERE r.organizer_id = invitation_row.organizer_id AND lower(r.name) = 'agent' LIMIT 1;
  IF role_id IS NULL THEN
    INSERT INTO public.organizer_roles (organizer_id, name, permissions)
    VALUES (invitation_row.organizer_id, 'Agent', '{"sell": true}'::JSONB)
    RETURNING id INTO role_id;
  END IF;

  INSERT INTO public.organizer_members (organizer_id, user_id, role_id, status)
  VALUES (invitation_row.organizer_id, auth.uid(), role_id, 'pending')
  ON CONFLICT (organizer_id, user_id) DO NOTHING;
  SELECT * INTO member_row FROM public.organizer_members
  WHERE organizer_id = invitation_row.organizer_id AND user_id = auth.uid()
  FOR UPDATE;
  IF member_row.status NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Organization membership is inactive';
  END IF;
  IF member_row.role_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.organizer_roles r WHERE r.id = member_row.role_id AND lower(r.name) = 'agent'
  ) THEN RAISE EXCEPTION 'This account already has a different organization role'; END IF;
  IF member_row.status = 'pending' THEN
    UPDATE public.organizer_members SET status = 'active'
    WHERE id = member_row.id AND status = 'pending';
  END IF;

  IF invitation_row.event_id IS NOT NULL AND (invitation_row.can_sell OR invitation_row.can_validate) THEN
    INSERT INTO public.agent_assignments (
      organizer_id, user_id, organizer_member_id, event_id, ticket_tier_ids,
      allow_all_ticket_types, commission_rate, ticket_limit, sales_limit,
      can_sell, can_validate, status, starts_at
    ) VALUES (
      invitation_row.organizer_id, auth.uid(), member_row.id, invitation_row.event_id,
      invitation_row.ticket_tier_ids,
      cardinality(invitation_row.ticket_tier_ids) = 0,
      invitation_row.commission_rate, invitation_row.ticket_limit, invitation_row.sales_limit,
      invitation_row.can_sell, invitation_row.can_validate, 'active', NOW()
    )
    ON CONFLICT (user_id, organizer_id, event_id) DO UPDATE SET
      organizer_member_id = EXCLUDED.organizer_member_id,
      ticket_tier_ids = EXCLUDED.ticket_tier_ids,
      allow_all_ticket_types = EXCLUDED.allow_all_ticket_types,
      commission_rate = EXCLUDED.commission_rate,
      ticket_limit = EXCLUDED.ticket_limit,
      sales_limit = EXCLUDED.sales_limit,
      can_sell = EXCLUDED.can_sell,
      can_validate = EXCLUDED.can_validate,
      status = 'active', starts_at = NOW(), ends_at = NULL, updated_at = NOW()
    RETURNING * INTO assignment_row;
  END IF;

  UPDATE public.agent_invitations
  SET user_id = auth.uid(), status = 'accepted', accepted_at = NOW(), token_hash = NULL
  WHERE id = invitation_row.id;
  INSERT INTO public.agent_access_audit (
    actor_user_id, organizer_id, invitation_id, assignment_id, action, metadata
  ) VALUES (
    auth.uid(), invitation_row.organizer_id, invitation_row.id, assignment_row.id,
    'agent_invitation_accepted', jsonb_build_object('event_id', invitation_row.event_id)
  );
  RETURN QUERY SELECT TRUE, invitation_row.organizer_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_agent_invitation(p_invitation_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE invitation_row public.agent_invitations%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO invitation_row FROM public.agent_invitations
  WHERE id = p_invitation_id FOR UPDATE;
  IF NOT FOUND OR NOT public.can_manage_organizer_agents(invitation_row.organizer_id) THEN
    RAISE EXCEPTION 'Agent management permission required';
  END IF;
  IF invitation_row.status <> 'pending' THEN RAISE EXCEPTION 'Only pending invitations can be revoked'; END IF;
  UPDATE public.agent_invitations SET status = 'revoked', token_hash = NULL WHERE id = invitation_row.id;
  UPDATE public.agent_assignments SET status = 'revoked', updated_at = NOW()
  WHERE organizer_id = invitation_row.organizer_id AND user_id = invitation_row.user_id AND status = 'pending';
  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, invitation_id, action)
  VALUES (auth.uid(), invitation_row.organizer_id, invitation_row.id, 'agent_invitation_revoked');
  RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_agent_assignment(
  p_assignment_id UUID,
  p_ticket_tier_ids UUID[],
  p_allow_all_ticket_types BOOLEAN,
  p_commission_rate NUMERIC,
  p_ticket_limit INTEGER,
  p_sales_limit INTEGER,
  p_can_sell BOOLEAN,
  p_can_validate BOOLEAN,
  p_status TEXT,
  p_starts_at TIMESTAMPTZ,
  p_ends_at TIMESTAMPTZ DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE assignment_row public.agent_assignments%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO assignment_row FROM public.agent_assignments
  WHERE id = p_assignment_id FOR UPDATE;
  IF NOT FOUND OR NOT public.can_manage_organizer_agents(assignment_row.organizer_id) THEN
    RAISE EXCEPTION 'Agent management permission required';
  END IF;
  IF assignment_row.user_id = auth.uid() THEN RAISE EXCEPTION 'You cannot change your own agent permissions'; END IF;
  IF p_commission_rate IS NULL OR p_commission_rate < 0 OR p_commission_rate > 100 THEN RAISE EXCEPTION 'Invalid commission rate'; END IF;
  IF p_ticket_limit IS NOT NULL AND p_ticket_limit < 0 OR p_sales_limit IS NOT NULL AND p_sales_limit < 0 THEN RAISE EXCEPTION 'Limits cannot be negative'; END IF;
  IF p_status NOT IN ('active', 'paused', 'pending', 'revoked', 'expired') THEN RAISE EXCEPTION 'Invalid assignment status'; END IF;
  IF p_starts_at IS NULL OR (p_ends_at IS NOT NULL AND p_ends_at <= p_starts_at) THEN RAISE EXCEPTION 'Invalid assignment dates'; END IF;
  IF p_allow_all_ticket_types AND cardinality(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) > 0 THEN RAISE EXCEPTION 'Choose all ticket types or specific ticket types'; END IF;
  IF NOT p_allow_all_ticket_types AND EXISTS (
    SELECT 1 FROM unnest(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) AS tier_id
    WHERE NOT EXISTS (SELECT 1 FROM public.ticket_tiers t WHERE t.id = tier_id AND t.event_id = assignment_row.event_id)
  ) THEN RAISE EXCEPTION 'A selected ticket tier does not belong to the assigned event'; END IF;

  UPDATE public.agent_assignments SET
    ticket_tier_ids = COALESCE(p_ticket_tier_ids, '{}'::UUID[]),
    allow_all_ticket_types = p_allow_all_ticket_types,
    commission_rate = p_commission_rate,
    ticket_limit = p_ticket_limit,
    sales_limit = p_sales_limit,
    can_sell = COALESCE(p_can_sell, FALSE),
    can_validate = COALESCE(p_can_validate, FALSE),
    status = p_status,
    starts_at = p_starts_at,
    ends_at = p_ends_at,
    updated_at = NOW()
  WHERE id = assignment_row.id;
  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, assignment_id, action, metadata)
  VALUES (auth.uid(), assignment_row.organizer_id, assignment_row.id, 'agent_assignment_updated',
    jsonb_build_object('status', p_status, 'can_sell', p_can_sell, 'can_validate', p_can_validate));
  RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_agent_to_event(
  p_organizer_id UUID,
  p_user_id UUID,
  p_event_id UUID,
  p_ticket_tier_ids UUID[] DEFAULT '{}'::UUID[],
  p_can_sell BOOLEAN DEFAULT TRUE,
  p_can_validate BOOLEAN DEFAULT FALSE,
  p_commission_rate NUMERIC DEFAULT 0,
  p_ticket_limit INTEGER DEFAULT NULL,
  p_sales_limit INTEGER DEFAULT NULL,
  p_status TEXT DEFAULT 'active',
  p_starts_at TIMESTAMPTZ DEFAULT NOW(),
  p_ends_at TIMESTAMPTZ DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE member_row public.organizer_members%ROWTYPE;
  assignment_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.can_manage_organizer_agents(p_organizer_id) THEN RAISE EXCEPTION 'Agent management permission required'; END IF;
  IF p_user_id = auth.uid() THEN RAISE EXCEPTION 'You cannot assign yourself as an agent'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.events WHERE id = p_event_id AND organizer_id = p_organizer_id) THEN RAISE EXCEPTION 'Event does not belong to this organization'; END IF;
  IF p_commission_rate IS NULL OR p_commission_rate < 0 OR p_commission_rate > 100 THEN RAISE EXCEPTION 'Invalid commission rate'; END IF;
  IF p_ticket_limit IS NOT NULL AND p_ticket_limit < 0 OR p_sales_limit IS NOT NULL AND p_sales_limit < 0 THEN RAISE EXCEPTION 'Limits cannot be negative'; END IF;
  IF p_status NOT IN ('active', 'paused', 'pending', 'revoked', 'expired') THEN RAISE EXCEPTION 'Invalid assignment status'; END IF;
  IF p_starts_at IS NULL OR (p_ends_at IS NOT NULL AND p_ends_at <= p_starts_at) THEN RAISE EXCEPTION 'Invalid assignment dates'; END IF;
  IF EXISTS (
    SELECT 1 FROM unnest(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) AS tier_id
    WHERE NOT EXISTS (SELECT 1 FROM public.ticket_tiers t WHERE t.id = tier_id AND t.event_id = p_event_id)
  ) THEN RAISE EXCEPTION 'A selected ticket tier does not belong to this event'; END IF;

  SELECT * INTO member_row FROM public.organizer_members
  WHERE organizer_id = p_organizer_id AND user_id = p_user_id AND status = 'active';
  IF NOT FOUND THEN RAISE EXCEPTION 'An accepted organization member is required'; END IF;
  IF member_row.role_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.organizer_roles r WHERE r.id = member_row.role_id AND lower(r.name) = 'agent'
  ) THEN RAISE EXCEPTION 'This account already has a different organization role'; END IF;
  INSERT INTO public.agent_assignments (
    organizer_id, user_id, organizer_member_id, event_id, ticket_tier_ids,
    allow_all_ticket_types, commission_rate, ticket_limit, sales_limit,
    can_sell, can_validate, status, starts_at, ends_at
  ) VALUES (
    p_organizer_id, p_user_id, member_row.id, p_event_id,
    COALESCE(p_ticket_tier_ids, '{}'::UUID[]), cardinality(COALESCE(p_ticket_tier_ids, '{}'::UUID[])) = 0,
    p_commission_rate, p_ticket_limit, p_sales_limit,
    COALESCE(p_can_sell, FALSE), COALESCE(p_can_validate, FALSE), p_status, p_starts_at, p_ends_at
  )
  ON CONFLICT (user_id, organizer_id, event_id) DO UPDATE SET
    ticket_tier_ids = EXCLUDED.ticket_tier_ids,
    allow_all_ticket_types = EXCLUDED.allow_all_ticket_types,
    commission_rate = EXCLUDED.commission_rate,
    ticket_limit = EXCLUDED.ticket_limit,
    sales_limit = EXCLUDED.sales_limit,
    can_sell = EXCLUDED.can_sell,
    can_validate = EXCLUDED.can_validate,
    status = EXCLUDED.status, starts_at = EXCLUDED.starts_at,
    ends_at = EXCLUDED.ends_at, updated_at = NOW()
  RETURNING id INTO assignment_id;
  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, assignment_id, action, metadata)
  VALUES (auth.uid(), p_organizer_id, assignment_id, 'agent_assigned_to_event',
    jsonb_build_object('user_id', p_user_id, 'event_id', p_event_id));
  RETURN assignment_id;
END;
$$;

-- Idempotent replacement for legacy sale creation. The client must reuse a request
-- UUID when retrying; payment confirmation remains in the existing trusted workflow.
CREATE OR REPLACE FUNCTION public.create_agent_sale_idempotent(
  p_assignment_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT,
  p_payment_mode TEXT,
  p_client_request_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  assignment_row public.agent_assignments%ROWTYPE;
  tier_row public.ticket_tiers%ROWTYPE;
  event_row public.events%ROWTYPE;
  settings_row public.platform_settings%ROWTYPE;
  existing_order_id UUID;
  created_order_id UUID;
  buyer_user_id UUID;
  sold_count INTEGER;
  unit_count INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_client_request_id IS NULL THEN RAISE EXCEPTION 'A sale retry key is required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT || p_client_request_id::TEXT, 0));
  SELECT s.order_id INTO existing_order_id FROM public.agent_sales s
  WHERE s.agent_user_id = auth.uid() AND s.client_request_id = p_client_request_id;
  IF existing_order_id IS NOT NULL THEN RETURN existing_order_id; END IF;

  SELECT * INTO assignment_row FROM public.agent_assignments a
  WHERE a.id = p_assignment_id AND a.user_id = auth.uid() AND a.status = 'active' AND a.can_sell = TRUE
  FOR UPDATE;
  IF NOT FOUND OR assignment_row.starts_at > NOW() OR (assignment_row.ends_at IS NOT NULL AND assignment_row.ends_at <= NOW()) THEN
    RAISE EXCEPTION 'Ticket sales are not enabled for this assignment';
  END IF;
  IF NOT public.is_approved_organizer(assignment_row.organizer_id) THEN RAISE EXCEPTION 'This organization is not currently approved'; END IF;
  SELECT * INTO event_row FROM public.events e WHERE e.id = assignment_row.event_id FOR SHARE;
  IF NOT FOUND OR event_row.status <> 'published'
    OR (event_row.date + COALESCE(event_row.end_time, event_row.time, '23:59:59')::TIME) < NOW() THEN
    RAISE EXCEPTION 'This event is not available for sale';
  END IF;
  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN RAISE EXCEPTION 'Ticket sales are currently paused'; END IF;

  SELECT * INTO tier_row FROM public.ticket_tiers t
  WHERE t.id = p_ticket_tier_id AND t.event_id = assignment_row.event_id FOR UPDATE;
  IF NOT FOUND OR (NOT assignment_row.allow_all_ticket_types AND NOT (p_ticket_tier_id = ANY(assignment_row.ticket_tier_ids))) THEN
    RAISE EXCEPTION 'Ticket type is not assigned';
  END IF;
  unit_count := GREATEST(1, COALESCE(tier_row.group_size, 1));
  IF settings_row.max_tickets_per_order IS NOT NULL AND p_quantity * unit_count > settings_row.max_tickets_per_order THEN
    RAISE EXCEPTION 'The maximum ticket quantity per order is %', settings_row.max_tickets_per_order;
  END IF;
  IF p_quantity IS NULL OR p_quantity < 1 OR tier_row.sold + p_quantity * unit_count > tier_row.quantity THEN
    RAISE EXCEPTION 'Ticket inventory limit exceeded';
  END IF;
  IF tier_row.expires_at IS NOT NULL AND tier_row.expires_at < CURRENT_DATE THEN RAISE EXCEPTION 'Ticket tier has expired'; END IF;
  SELECT COALESCE(SUM(s.quantity), 0)::INTEGER INTO sold_count
  FROM public.agent_sales s WHERE s.assignment_id = assignment_row.id AND s.status IN ('awaiting_payment', 'paid');
  IF assignment_row.ticket_limit IS NOT NULL AND sold_count + p_quantity * unit_count > assignment_row.ticket_limit THEN RAISE EXCEPTION 'Agent ticket limit exceeded'; END IF;
  IF assignment_row.sales_limit IS NOT NULL AND sold_count + p_quantity > assignment_row.sales_limit THEN RAISE EXCEPTION 'Agent sales limit exceeded'; END IF;
  IF p_payment_mode NOT IN ('mobile_money', 'card', 'cash') THEN RAISE EXCEPTION 'Unsupported agent payment method'; END IF;

  SELECT p.id INTO buyer_user_id FROM public.profiles p
  WHERE p_holder_email IS NOT NULL AND lower(p.email) = lower(trim(p_holder_email)) LIMIT 1;
  INSERT INTO public.orders (
    customer_id, event_id, organizer_id, agent_assignment_id, status,
    subtotal, service_fee, total, payment_method, holder_name, holder_email, holder_phone
  ) VALUES (
    COALESCE(buyer_user_id, auth.uid()), assignment_row.event_id, assignment_row.organizer_id,
    assignment_row.id, 'pending', tier_row.price * p_quantity,
    ROUND(tier_row.price * p_quantity * CASE
      WHEN tier_row.price <= 0 THEN settings_row.service_fee_free_percent
      WHEN COALESCE(tier_row.group_size, 1) > 1 OR tier_row.name ILIKE '%table%' THEN settings_row.service_fee_table_percent
      WHEN tier_row.ticket_type = 'consumable' THEN settings_row.service_fee_consumable_percent
      ELSE settings_row.service_fee_percent END / 100.0)::INTEGER,
    tier_row.price * p_quantity + ROUND(tier_row.price * p_quantity * CASE
      WHEN tier_row.price <= 0 THEN settings_row.service_fee_free_percent
      WHEN COALESCE(tier_row.group_size, 1) > 1 OR tier_row.name ILIKE '%table%' THEN settings_row.service_fee_table_percent
      WHEN tier_row.ticket_type = 'consumable' THEN settings_row.service_fee_consumable_percent
      ELSE settings_row.service_fee_percent END / 100.0)::INTEGER,
    CASE WHEN p_payment_mode = 'cash' THEN 'cash' ELSE NULL END,
    NULLIF(trim(p_holder_name), ''), NULLIF(lower(trim(p_holder_email)), ''), NULLIF(trim(p_holder_phone), '')
  ) RETURNING id INTO created_order_id;

  INSERT INTO public.order_items (order_id, ticket_tier_id, quantity, unit_price, total_price)
  VALUES (created_order_id, tier_row.id, p_quantity * unit_count, tier_row.price, tier_row.price * p_quantity);
  INSERT INTO public.agent_sales (
    order_id, assignment_id, agent_user_id, organizer_id, quantity, payment_mode,
    client_request_id, commission_rate_snapshot
  ) VALUES (
    created_order_id, assignment_row.id, auth.uid(), assignment_row.organizer_id,
    p_quantity * unit_count, p_payment_mode, p_client_request_id, assignment_row.commission_rate
  );
  RETURN created_order_id;
END;
$$;

-- Disable the non-idempotent legacy entry point. Older records and reads are untouched.
REVOKE ALL ON FUNCTION public.create_agent_sale(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.invite_agent_by_email(UUID, TEXT, UUID, UUID[], NUMERIC, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;

-- Preserve acceptance for pre-migration invitations only. New invitations must
-- use the one-time token and every accepted account must have a verified email.
CREATE OR REPLACE FUNCTION public.respond_to_agent_invitation(p_invitation_id UUID, p_accept BOOLEAN)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  invitation_row public.agent_invitations%ROWTYPE;
  member_row public.organizer_members%ROWTYPE;
  account_email TEXT;
  confirmed_at TIMESTAMPTZ;
  role_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO invitation_row FROM public.agent_invitations
  WHERE id = p_invitation_id AND user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND OR invitation_row.status <> 'pending' OR invitation_row.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Invitation is no longer available';
  END IF;
  IF invitation_row.token_hash IS NOT NULL THEN RAISE EXCEPTION 'Use the single-use invitation link to accept this invitation'; END IF;
  SELECT lower(u.email), u.email_confirmed_at INTO account_email, confirmed_at
  FROM auth.users u WHERE u.id = auth.uid();
  IF p_accept AND (confirmed_at IS NULL OR account_email IS NULL OR account_email <> lower(invitation_row.invite_email)) THEN
    RAISE EXCEPTION 'Verify and use the invited email address before accepting';
  END IF;

  IF p_accept THEN
    IF NOT EXISTS (SELECT 1 FROM public.organizers o WHERE o.id = invitation_row.organizer_id AND o.account_status = 'approved') THEN
      RAISE EXCEPTION 'This organization is not currently approved';
    END IF;
    SELECT r.id INTO role_id FROM public.organizer_roles r
    WHERE r.organizer_id = invitation_row.organizer_id AND lower(r.name) = 'agent' LIMIT 1;
    IF role_id IS NULL THEN
      INSERT INTO public.organizer_roles (organizer_id, name, permissions)
      VALUES (invitation_row.organizer_id, 'Agent', '{"sell": true}'::JSONB)
      RETURNING id INTO role_id;
    END IF;
    INSERT INTO public.organizer_members (organizer_id, user_id, role_id, status)
    VALUES (invitation_row.organizer_id, auth.uid(), role_id, 'pending')
    ON CONFLICT (organizer_id, user_id) DO NOTHING;
    SELECT * INTO member_row FROM public.organizer_members
    WHERE organizer_id = invitation_row.organizer_id AND user_id = auth.uid() FOR UPDATE;
    IF member_row.role_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.organizer_roles r WHERE r.id = member_row.role_id AND lower(r.name) = 'agent'
    ) THEN RAISE EXCEPTION 'This account already has a different organization role'; END IF;
    UPDATE public.organizer_members SET status = 'active'
    WHERE organizer_id = invitation_row.organizer_id AND user_id = auth.uid() AND status = 'pending';
    UPDATE public.agent_invitations SET status = 'accepted', accepted_at = NOW()
    WHERE id = invitation_row.id;
    UPDATE public.agent_assignments SET status = 'active', updated_at = NOW()
    WHERE organizer_id = invitation_row.organizer_id AND user_id = auth.uid() AND status = 'pending';
  ELSE
    UPDATE public.agent_invitations SET status = 'declined', declined_at = NOW()
    WHERE id = invitation_row.id;
    UPDATE public.agent_assignments SET status = 'revoked', updated_at = NOW()
    WHERE organizer_id = invitation_row.organizer_id AND user_id = auth.uid() AND status = 'pending';
  END IF;
  INSERT INTO public.agent_access_audit (actor_user_id, organizer_id, invitation_id, action)
  VALUES (auth.uid(), invitation_row.organizer_id, invitation_row.id,
    CASE WHEN p_accept THEN 'legacy_agent_invitation_accepted' ELSE 'legacy_agent_invitation_declined' END);
  RETURN invitation_row.organizer_id;
END;
$$;
REVOKE ALL ON FUNCTION public.respond_to_agent_invitation(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_agent_invitation(UUID, BOOLEAN) TO authenticated;

-- The old test-payment RPC is retained only for zero-price attendee checkout.
-- No authenticated caller can use it to mark paid or agent-assisted orders paid.
CREATE OR REPLACE FUNCTION public.complete_test_ticket_order(p_order_id UUID, p_payment_method TEXT DEFAULT 'card')
RETURNS TABLE (ticket_id UUID, qr_code TEXT, holder_name TEXT, holder_email TEXT, event_id UUID, ticket_tier_id UUID, created_at TIMESTAMPTZ)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  order_row RECORD;
  item_row RECORD;
  holder_row RECORD;
  settings_row public.platform_settings%ROWTYPE;
  index_value INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_payment_method <> 'free' THEN RAISE EXCEPTION 'Paid orders must use the configured payment provider'; END IF;
  SELECT o.* INTO order_row FROM public.orders o
  WHERE o.id = p_order_id AND o.customer_id = auth.uid() AND o.agent_assignment_id IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;
  IF order_row.status = 'confirmed' THEN
    IF order_row.payment_provider <> 'free' THEN RAISE EXCEPTION 'Only confirmed free orders can be returned'; END IF;
    RETURN QUERY SELECT t.id, t.qr_code, t.holder_name, t.holder_email, t.event_id, t.ticket_tier_id, t.created_at
    FROM public.tickets t WHERE t.order_id = p_order_id;
    RETURN;
  END IF;
  IF order_row.status <> 'pending' OR COALESCE(order_row.total, 0) <> 0 OR COALESCE(order_row.subtotal, 0) <> 0 THEN
    RAISE EXCEPTION 'Only zero-price orders can use free checkout';
  END IF;
  SELECT * INTO settings_row FROM public.platform_settings WHERE id = TRUE;
  IF NOT FOUND OR NOT settings_row.ticket_sales_enabled THEN RAISE EXCEPTION 'Ticket sales are currently paused'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.events e WHERE e.id = order_row.event_id AND e.status = 'published') THEN
    RAISE EXCEPTION 'This event is not available for purchase';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.order_items oi WHERE oi.order_id = p_order_id)
    OR EXISTS (
      SELECT 1 FROM public.order_items oi JOIN public.ticket_tiers tt ON tt.id = oi.ticket_tier_id
      WHERE oi.order_id = p_order_id AND (tt.price > 0 OR tt.event_id <> order_row.event_id)
    ) THEN RAISE EXCEPTION 'This is not a valid free ticket order'; END IF;

  UPDATE public.orders SET status = 'confirmed', payment_provider = 'free',
    payment_reference = 'free-' || p_order_id::TEXT, payment_method = NULL
  WHERE id = p_order_id;

  FOR item_row IN
    SELECT oi.*, tt.quantity AS capacity, tt.sold
    FROM public.order_items oi JOIN public.ticket_tiers tt ON tt.id = oi.ticket_tier_id
    WHERE oi.order_id = p_order_id FOR UPDATE OF tt
  LOOP
    IF item_row.sold + item_row.quantity > item_row.capacity THEN RAISE EXCEPTION 'Tickets are no longer available'; END IF;
    index_value := 0;
    FOR holder_row IN
      SELECT value FROM jsonb_array_elements(CASE WHEN jsonb_typeof(item_row.holder_details) = 'array' THEN item_row.holder_details ELSE '[]'::jsonb END)
      LIMIT item_row.quantity
    LOOP
      RETURN QUERY INSERT INTO public.tickets (order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status)
      VALUES (p_order_id, item_row.ticket_tier_id, order_row.event_id, COALESCE(holder_row.value ->> 'name', order_row.holder_name), order_row.holder_email, order_row.holder_phone, 'valid')
      RETURNING tickets.id, tickets.qr_code, tickets.holder_name, tickets.holder_email, tickets.event_id, tickets.ticket_tier_id, tickets.created_at;
      index_value := index_value + 1;
    END LOOP;
    WHILE index_value < item_row.quantity LOOP
      RETURN QUERY INSERT INTO public.tickets (order_id, ticket_tier_id, event_id, holder_name, holder_email, holder_phone, status)
      VALUES (p_order_id, item_row.ticket_tier_id, order_row.event_id, order_row.holder_name, order_row.holder_email, order_row.holder_phone, 'valid')
      RETURNING tickets.id, tickets.qr_code, tickets.holder_name, tickets.holder_email, tickets.event_id, tickets.ticket_tier_id, tickets.created_at;
      index_value := index_value + 1;
    END LOOP;
    UPDATE public.ticket_tiers SET sold = sold + item_row.quantity WHERE id = item_row.ticket_tier_id;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.complete_test_ticket_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_test_ticket_order(UUID, TEXT) TO authenticated;

-- Commission creation remains tied to trusted order confirmation. Snapshot the
-- policy at sale time and write reversal ledger entries once on full refunds/cancels.
CREATE OR REPLACE FUNCTION public.record_agent_sale_after_payment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  sale_row public.agent_sales%ROWTYPE;
  assignment_rate NUMERIC(5,2);
  commission_amount INTEGER;
  commission_row public.commissions%ROWTYPE;
BEGIN
  IF NEW.agent_assignment_id IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO sale_row FROM public.agent_sales s WHERE s.order_id = NEW.id FOR UPDATE;
  IF NOT FOUND THEN RETURN NEW; END IF;

  IF NEW.status = 'confirmed' AND OLD.status IS DISTINCT FROM NEW.status THEN
    IF sale_row.status <> 'paid' THEN
      assignment_rate := COALESCE(sale_row.commission_rate_snapshot, (
        SELECT a.commission_rate FROM public.agent_assignments a WHERE a.id = sale_row.assignment_id
      ));
      IF assignment_rate IS NULL THEN RAISE EXCEPTION 'Agent commission rate is unavailable'; END IF;
      commission_amount := ROUND(NEW.subtotal * assignment_rate / 100.0)::INTEGER;
      UPDATE public.agent_sales SET status = 'paid', paid_at = COALESCE(paid_at, NOW()) WHERE id = sale_row.id;
      INSERT INTO public.commissions (sale_id, assignment_id, agent_user_id, organizer_id, rate, amount)
      VALUES (sale_row.id, sale_row.assignment_id, sale_row.agent_user_id, sale_row.organizer_id, assignment_rate, commission_amount)
      ON CONFLICT (sale_id) DO NOTHING;
      SELECT * INTO commission_row FROM public.commissions c WHERE c.sale_id = sale_row.id;
      INSERT INTO public.commission_ledger (agent_user_id, organizer_id, commission_id, entry_type, amount, idempotency_key)
      VALUES (commission_row.agent_user_id, commission_row.organizer_id, commission_row.id, 'commission', commission_row.amount,
        'agent-commission:' || sale_row.id::TEXT)
      ON CONFLICT (idempotency_key) DO NOTHING;
      INSERT INTO public.notifications (user_id, organizer_id, type, title, body)
      VALUES (sale_row.agent_user_id, sale_row.organizer_id, 'payment', 'Agent sale completed', 'Your agent sale has been paid and your commission is pending.')
      ON CONFLICT DO NOTHING;
    END IF;
  ELSIF NEW.status IN ('refunded', 'cancelled') AND OLD.status IS DISTINCT FROM NEW.status THEN
    UPDATE public.agent_sales
    SET status = CASE WHEN NEW.status = 'refunded' THEN 'refunded' ELSE 'cancelled' END
    WHERE id = sale_row.id AND status IN ('awaiting_payment', 'paid');
    IF sale_row.status = 'paid' THEN
      UPDATE public.commissions SET status = 'reversed'
      WHERE sale_id = sale_row.id AND status <> 'reversed'
      RETURNING * INTO commission_row;
      IF FOUND THEN
        INSERT INTO public.commission_ledger (agent_user_id, organizer_id, commission_id, entry_type, amount, idempotency_key)
        VALUES (commission_row.agent_user_id, commission_row.organizer_id, commission_row.id, 'reversal', -commission_row.amount,
          'agent-commission-reversal:' || sale_row.id::TEXT)
        ON CONFLICT (idempotency_key) DO NOTHING;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS record_agent_sale_after_payment_on_order ON public.orders;
CREATE TRIGGER record_agent_sale_after_payment_on_order
AFTER UPDATE OF status ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.record_agent_sale_after_payment();
REVOKE ALL ON FUNCTION public.record_agent_sale_after_payment() FROM PUBLIC, anon, authenticated;

-- Atomic, event-scoped validation. The QR value is used only for lookup and is
-- never returned or written to audit. No attendee email/phone is exposed.
CREATE OR REPLACE FUNCTION public.validate_agent_ticket(p_qr_code TEXT, p_event_id UUID)
RETURNS TABLE (ticket_status TEXT, event_title TEXT, ticket_name TEXT, checked_in_at TIMESTAMPTZ)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  ticket_row RECORD;
  event_row public.events%ROWTYPE;
  scans_enabled BOOLEAN;
  validation_outcome TEXT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NULLIF(btrim(p_qr_code), '') IS NULL OR p_event_id IS NULL THEN RAISE EXCEPTION 'Ticket code and assigned event are required'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.agent_assignments a
    WHERE a.user_id = auth.uid() AND a.event_id = p_event_id AND a.status = 'active'
      AND a.can_validate = TRUE AND a.starts_at <= NOW()
      AND (a.ends_at IS NULL OR a.ends_at > NOW())
      AND public.is_approved_organizer(a.organizer_id)
  ) THEN RAISE EXCEPTION 'Active ticket validation assignment required'; END IF;
  SELECT COALESCE(s.checkin_enabled, TRUE) INTO scans_enabled
  FROM public.platform_settings s WHERE s.id = TRUE;
  IF NOT COALESCE(scans_enabled, TRUE) THEN RAISE EXCEPTION 'Check-in is currently paused by the platform'; END IF;

  SELECT e.* INTO event_row FROM public.events e WHERE e.id = p_event_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Assigned event not found'; END IF;
  SELECT t.id, t.event_id, t.status, t.checked_in_at, t.ticket_tier_id, o.status AS order_status,
    EXISTS (SELECT 1 FROM public.refund_requests rr WHERE rr.ticket_id = t.id AND rr.status = 'processed') AS refund_processed
  INTO ticket_row
  FROM public.tickets t
  JOIN public.orders o ON o.id = t.order_id
  WHERE t.qr_code = p_qr_code
  FOR UPDATE OF t;

  IF NOT FOUND THEN
    validation_outcome := 'invalid';
    INSERT INTO public.ticket_validation_attempts (actor_user_id, organizer_id, event_id, outcome)
    VALUES (auth.uid(), event_row.organizer_id, p_event_id, validation_outcome);
    RETURN QUERY SELECT validation_outcome, event_row.title, NULL::TEXT, NULL::TIMESTAMPTZ;
    RETURN;
  END IF;
  IF ticket_row.event_id <> p_event_id THEN
    validation_outcome := 'wrong_event';
    INSERT INTO public.ticket_validation_attempts (actor_user_id, organizer_id, event_id, outcome)
    VALUES (auth.uid(), event_row.organizer_id, p_event_id, validation_outcome);
    RETURN QUERY SELECT 'invalid'::TEXT, event_row.title, NULL::TEXT, NULL::TIMESTAMPTZ;
    RETURN;
  END IF;

  IF ticket_row.status = 'used' THEN
    validation_outcome := 'already_used';
  ELSIF ticket_row.status <> 'valid' OR ticket_row.order_status <> 'confirmed' OR ticket_row.refund_processed
    OR event_row.status <> 'published'
    OR (event_row.date + COALESCE(event_row.end_time, event_row.time, '23:59:59')::TIME) < NOW() THEN
    validation_outcome := 'ineligible';
  ELSE
    UPDATE public.tickets t SET status = 'used', checked_in_at = NOW()
    WHERE t.id = ticket_row.id AND t.status = 'valid'
    RETURNING t.checked_in_at INTO ticket_row.checked_in_at;
    IF NOT FOUND THEN
      validation_outcome := 'already_used';
    ELSE
      validation_outcome := 'valid';
    END IF;
  END IF;

  INSERT INTO public.ticket_validation_attempts (actor_user_id, organizer_id, event_id, ticket_id, outcome)
  VALUES (auth.uid(), event_row.organizer_id, p_event_id, ticket_row.id, validation_outcome);
  SELECT tt.name INTO ticket_row.ticket_name FROM public.ticket_tiers tt WHERE tt.id = ticket_row.ticket_tier_id;
  RETURN QUERY SELECT validation_outcome, event_row.title, ticket_row.ticket_name, ticket_row.checked_in_at;
END;
$$;

-- Existing organizers continue using check_in_ticket(). Agent callers must use
-- validate_agent_ticket(), whose assignment grant is checked on every scan.
REVOKE ALL ON FUNCTION public.validate_agent_ticket(TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.validate_agent_ticket(TEXT, UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.create_agent_invitation(UUID, TEXT, UUID, UUID[], BOOLEAN, BOOLEAN, NUMERIC, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_agent_invitation(UUID, TEXT, UUID, UUID[], BOOLEAN, BOOLEAN, NUMERIC, INTEGER, INTEGER, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.accept_agent_invitation_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_agent_invitation_token(TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.revoke_agent_invitation(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_agent_invitation(UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.update_agent_assignment(UUID, UUID[], BOOLEAN, NUMERIC, INTEGER, INTEGER, BOOLEAN, BOOLEAN, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_agent_assignment(UUID, UUID[], BOOLEAN, NUMERIC, INTEGER, INTEGER, BOOLEAN, BOOLEAN, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
REVOKE ALL ON FUNCTION public.assign_agent_to_event(UUID, UUID, UUID, UUID[], BOOLEAN, BOOLEAN, NUMERIC, INTEGER, INTEGER, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_agent_to_event(UUID, UUID, UUID, UUID[], BOOLEAN, BOOLEAN, NUMERIC, INTEGER, INTEGER, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
REVOKE ALL ON FUNCTION public.create_agent_sale_idempotent(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_agent_sale_idempotent(UUID, UUID, INTEGER, TEXT, TEXT, TEXT, TEXT, UUID) TO authenticated;
