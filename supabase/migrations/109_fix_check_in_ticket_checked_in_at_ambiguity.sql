-- Migration 084 reintroduced an unqualified RETURNING checked_in_at in this
-- table-returning function. The output parameter has the same name, so
-- PL/pgSQL cannot resolve the RETURNING reference. Qualify the target column
-- while preserving the established scanner authorization and event lifecycle.
DO $$
BEGIN
  IF to_regprocedure('public.check_in_ticket(text)') IS NULL THEN
    RAISE EXCEPTION 'The existing check_in_ticket(text) RPC is required before migration 109';
  END IF;
  IF to_regprocedure('public.has_organizer_permission(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'The organizer check-in permission helper is required before migration 109';
  END IF;
  IF to_regclass('public.tickets') IS NULL
    OR to_regclass('public.events') IS NULL
    OR to_regclass('public.ticket_tiers') IS NULL THEN
    RAISE EXCEPTION 'Tickets, events, and ticket tiers are required before migration 109';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'events' AND column_name = 'end_date'
  ) THEN
    RAISE EXCEPTION 'The event end_date column from migration 084 is required before migration 109';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.check_in_ticket(p_qr_code TEXT)
RETURNS TABLE (
  ticket_id UUID,
  event_id UUID,
  event_title TEXT,
  holder_name TEXT,
  ticket_name TEXT,
  ticket_status TEXT,
  checked_in_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  ticket_row RECORD;
  checked_row RECORD;
  event_ends_at TIMESTAMP;
BEGIN
  SELECT tickets.id, tickets.event_id, tickets.holder_name, tickets.status, tickets.checked_in_at,
    events.organizer_id, events.title AS event_title, events.status AS event_status,
    events.date AS event_date, events.end_date AS event_end_date,
    events.time AS event_time, events.end_time AS event_end_time,
    ticket_tiers.name AS ticket_name
  INTO ticket_row
  FROM public.tickets
  LEFT JOIN public.events ON events.id = tickets.event_id
  LEFT JOIN public.ticket_tiers ON ticket_tiers.id = tickets.ticket_tier_id
  WHERE tickets.qr_code = p_qr_code
  FOR UPDATE OF tickets;

  IF NOT FOUND OR ticket_row.organizer_id IS NULL
    OR NOT public.has_organizer_permission(ticket_row.organizer_id, 'checkin') THEN
    RETURN;
  END IF;

  IF ticket_row.status IN ('cancelled', 'used') THEN
    RETURN QUERY SELECT ticket_row.id, ticket_row.event_id, ticket_row.event_title,
      ticket_row.holder_name, ticket_row.ticket_name, ticket_row.status, ticket_row.checked_in_at;
    RETURN;
  END IF;

  event_ends_at := COALESCE(ticket_row.event_end_date, ticket_row.event_date)
    + COALESCE(
      ticket_row.event_end_time,
      CASE WHEN ticket_row.event_end_date IS NOT NULL THEN TIME '23:59:59' ELSE ticket_row.event_time END,
      TIME '23:59:59'
    );

  IF ticket_row.event_status IS DISTINCT FROM 'published' OR event_ends_at < NOW() THEN
    RETURN QUERY SELECT ticket_row.id, ticket_row.event_id, ticket_row.event_title,
      ticket_row.holder_name, ticket_row.ticket_name, 'cancelled'::TEXT, ticket_row.checked_in_at;
    RETURN;
  END IF;

  UPDATE public.tickets AS ticket
  SET status = 'used', checked_in_at = NOW()
  WHERE ticket.id = ticket_row.id
  RETURNING ticket.checked_in_at INTO checked_row;

  RETURN QUERY SELECT ticket_row.id, ticket_row.event_id, ticket_row.event_title,
    ticket_row.holder_name, ticket_row.ticket_name, 'valid'::TEXT, checked_row.checked_in_at;
END;
$$;

-- CREATE OR REPLACE preserves the existing function ACL. Migration 107's
-- authenticated-only EXECUTE grant and scanner authorization remain intact.
