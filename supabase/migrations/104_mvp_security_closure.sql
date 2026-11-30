-- Close remaining public visibility and legacy RPC gaps for the free-ticket MVP.
-- This migration is forward-only and preserves existing orders, tickets, and events.

DO $$
BEGIN
  IF to_regprocedure('public.qpassa_is_approved_organizer_owner(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migration 102 must be applied before migration 104';
  END IF;
  IF to_regprocedure('public.is_marketplace_enabled()') IS NULL THEN
    RAISE EXCEPTION 'The marketplace visibility function is required before migration 104';
  END IF;
END;
$$;

-- API roles need to read the public schema but must not create objects in the
-- schema used by SECURITY DEFINER functions' pinned search paths.
REVOKE CREATE ON SCHEMA public FROM PUBLIC, anon, authenticated;

-- Private and non-approved organizations are visible only to their owner and
-- platform administrators. Public organizer discovery honors both fields.
DROP POLICY IF EXISTS organizers_approved_public_read ON public.organizers;
CREATE POLICY organizers_approved_public_read ON public.organizers
  FOR SELECT TO anon, authenticated
  USING (
    (account_status = 'approved' AND visibility = 'public')
    OR user_id = auth.uid()
    OR public.is_platform_admin()
  );

-- Public event discovery and ticket-tier reads require a published event,
-- an approved public marketplace, and an approved organizer. Preserve the
-- attendee order-history reads introduced in migration 103.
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

DROP POLICY IF EXISTS ticket_tiers_public_or_owner_read ON public.ticket_tiers;
CREATE POLICY ticket_tiers_public_or_owner_read ON public.ticket_tiers
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.events e
      JOIN public.organizers o ON o.id = e.organizer_id
      WHERE e.id = ticket_tiers.event_id
        AND e.status = 'published'
        AND e.deleted_at IS NULL
        AND o.account_status = 'approved'
        AND o.visibility = 'public'
        AND public.is_marketplace_enabled()
    )
    OR EXISTS (
      SELECT 1 FROM public.events e
      WHERE e.id = ticket_tiers.event_id
        AND (public.qpassa_is_approved_organizer_owner(e.organizer_id) OR public.is_platform_admin())
    )
    OR EXISTS (
      SELECT 1
      FROM public.order_items oi
      JOIN public.orders o ON o.id = oi.order_id
      WHERE oi.ticket_tier_id = ticket_tiers.id
        AND o.customer_id = auth.uid()
    )
  );

-- RLS blocks unapproved owners from changing events. This database trigger
-- also blocks privileged code paths from publishing for a suspended organizer.
CREATE OR REPLACE FUNCTION public.qpassa_require_approved_organizer_event_publication()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE organizer_status TEXT;
BEGIN
  IF NEW.status = 'published' THEN
    SELECT o.account_status INTO organizer_status
    FROM public.organizers o
    WHERE o.id = NEW.organizer_id
    FOR SHARE;

    IF NOT FOUND OR organizer_status IS DISTINCT FROM 'approved' THEN
      RAISE EXCEPTION 'Only approved organizers can publish events';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS qpassa_require_approved_organizer_event_publication ON public.events;
CREATE TRIGGER qpassa_require_approved_organizer_event_publication
BEFORE INSERT OR UPDATE OF status, organizer_id ON public.events
FOR EACH ROW
EXECUTE FUNCTION public.qpassa_require_approved_organizer_event_publication();

-- create_free_ticket_order is SECURITY DEFINER and therefore bypasses RLS.
-- Guard every zero-total order insert and lock the organizer row so a concurrent
-- suspension cannot race a new reservation.
CREATE OR REPLACE FUNCTION public.qpassa_guard_free_order_organizer()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE organizer_status TEXT;
DECLARE event_organizer_id UUID;
DECLARE organizer_visibility TEXT;
BEGIN
  IF NEW.total IS DISTINCT FROM 0 THEN
    RETURN NEW;
  END IF;

  SELECT e.organizer_id, o.account_status, o.visibility
    INTO event_organizer_id, organizer_status, organizer_visibility
  FROM public.events e
  JOIN public.organizers o ON o.id = e.organizer_id
  WHERE e.id = NEW.event_id
    AND e.status = 'published'
    AND e.deleted_at IS NULL
  FOR SHARE OF e, o;

  IF NOT FOUND
    OR event_organizer_id IS DISTINCT FROM NEW.organizer_id
    OR organizer_status IS DISTINCT FROM 'approved'
    OR organizer_visibility IS DISTINCT FROM 'public'
  THEN
    RAISE EXCEPTION 'This event is not accepting reservations';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS qpassa_guard_free_order_organizer ON public.orders;
CREATE TRIGGER qpassa_guard_free_order_organizer
BEFORE INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.qpassa_guard_free_order_organizer();

-- Keep the public trending RPC, but return only events belonging to approved
-- organizers while respecting marketplace visibility.
CREATE OR REPLACE FUNCTION public.get_trending_event_ids(p_limit INTEGER DEFAULT 6)
RETURNS TABLE (
  event_id UUID,
  tickets_sold BIGINT,
  sell_through NUMERIC
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    e.id AS event_id,
    COALESCE(SUM(t.sold), 0)::BIGINT AS tickets_sold,
    CASE
      WHEN COALESCE(SUM(t.quantity), 0) > 0
        THEN COALESCE(SUM(t.sold), 0)::NUMERIC / SUM(t.quantity)
      ELSE 0::NUMERIC
    END AS sell_through
  FROM public.events e
  JOIN public.organizers o ON o.id = e.organizer_id
  LEFT JOIN public.ticket_tiers t ON t.event_id = e.id
  WHERE e.status = 'published'
    AND e.deleted_at IS NULL
    AND e.date + e.time > NOW()
    AND o.account_status = 'approved'
    AND o.visibility = 'public'
    AND public.is_marketplace_enabled()
  GROUP BY e.id
  ORDER BY
    COALESCE(SUM(t.sold), 0) DESC,
    CASE
      WHEN COALESCE(SUM(t.quantity), 0) > 0
        THEN COALESCE(SUM(t.sold), 0)::NUMERIC / SUM(t.quantity)
      ELSE 0::NUMERIC
    END DESC,
    e.date ASC,
    e.time ASC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 6), 1), 12);
$$;

-- Remove RPC access to agent sales/discovery, paid checkout, refunds,
-- commissions, and withdrawals. Internal MVP flows remain available through
-- their dedicated functions, including free reservations and organizer check-in.
DO $$
DECLARE fn RECORD;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = ANY (ARRAY[
        'get_public_event_ticket_agents',
        'get_public_ticket_fee_settings',
        'can_manage_organizer_agents',
        'invite_agent_by_email',
        'create_agent_invitation',
        'accept_agent_invitation_token',
        'respond_to_agent_invitation',
        'accept_agent_invitation',
        'revoke_agent_invitation',
        'update_agent_assignment',
        'assign_agent_to_event',
        'create_agent_sale',
        'create_agent_sale_idempotent',
        'confirm_agent_cash_sale',
        'quote_agent_manual_sale',
        'record_agent_manual_sale',
        'claim_my_agent_manual_tickets',
        'get_agent_cash_reconciliation',
        'record_agent_cash_handover',
        'release_matured_agent_commissions',
        'request_agent_withdrawal',
        'request_organizer_withdrawal',
        'cancel_organizer_withdrawal',
        'review_organizer_withdrawal',
        'request_ticket_refund',
        'review_ticket_refund',
        'admin_review_ticket_refund',
        'apply_agent_commission_refund',
        'create_ticket_order',
        'create_pending_ticket_order',
        'complete_test_ticket_order',
        'confirm_paid_ticket_order',
        'record_organizer_ticket_sale'
      ])
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role', fn.signature);
  END LOOP;
END;
$$;
