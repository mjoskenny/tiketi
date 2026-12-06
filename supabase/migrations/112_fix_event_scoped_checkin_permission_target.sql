-- Migration 111 checked permission using the event UUID, while
-- has_organizer_permission expects an organizer UUID. Resolve the event first,
-- then authorize against its organizer before looking up or modifying a ticket.
DO $$
BEGIN
  IF to_regprocedure('public.check_in_ticket(text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migration 111 event-scoped check-in RPC is required before migration 112';
  END IF;
  IF to_regprocedure('public.has_organizer_permission(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'The organizer check-in permission helper is required before migration 112';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.check_in_ticket(p_qr_code TEXT, p_event_id UUID)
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
SET search_path = public, pg_temp
AS $$
DECLARE
  ticket_row RECORD;
  checked_row RECORD;
  selected_event RECORD;
  event_ends_at TIMESTAMP;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NULLIF(BTRIM(p_qr_code), '') IS NULL OR p_event_id IS NULL THEN
    RAISE EXCEPTION 'Select an event and scan a ticket code';
  END IF;

  SELECT e.id, e.organizer_id, e.title, e.status,
    e.date AS event_date, e.end_date AS event_end_date,
    e.time AS event_time, e.end_time AS event_end_time
  INTO selected_event
  FROM public.events e
  WHERE e.id = p_event_id
  FOR SHARE;
  IF NOT FOUND OR NOT public.has_organizer_permission(selected_event.organizer_id, 'checkin') THEN
    RAISE EXCEPTION 'You are not authorized to check in tickets for this event';
  END IF;

  event_ends_at := COALESCE(selected_event.event_end_date, selected_event.event_date)
    + COALESCE(
      selected_event.event_end_time,
      CASE WHEN selected_event.event_end_date IS NOT NULL THEN TIME '23:59:59' ELSE selected_event.event_time END,
      TIME '23:59:59'
    );
  IF selected_event.status IS DISTINCT FROM 'published' OR event_ends_at < NOW() THEN
    RETURN QUERY SELECT NULL::UUID, p_event_id, selected_event.title,
      NULL::TEXT, NULL::TEXT, 'cancelled'::TEXT, NULL::TIMESTAMPTZ;
    RETURN;
  END IF;

  SELECT t.id, t.event_id, t.holder_name, t.status, t.checked_in_at,
    e.organizer_id, e.status AS event_status,
    e.date AS event_date, e.end_date AS event_end_date,
    e.time AS event_time, e.end_time AS event_end_time,
    tt.name AS ticket_name
  INTO ticket_row
  FROM public.tickets t
  LEFT JOIN public.events e ON e.id = t.event_id
  LEFT JOIN public.ticket_tiers tt ON tt.id = t.ticket_tier_id
  WHERE t.qr_code = p_qr_code
  FOR UPDATE OF t;

  IF NOT FOUND THEN
    RETURN QUERY SELECT NULL::UUID, p_event_id, selected_event.title,
      NULL::TEXT, NULL::TEXT, 'invalid'::TEXT, NULL::TIMESTAMPTZ;
    RETURN;
  END IF;

  -- A code for another event is rejected without revealing ticket-holder data
  -- and without changing the ticket's status or checked_in_at value.
  IF ticket_row.event_id IS DISTINCT FROM p_event_id THEN
    RETURN QUERY SELECT NULL::UUID, p_event_id, selected_event.title,
      NULL::TEXT, NULL::TEXT, 'wrong_event'::TEXT, NULL::TIMESTAMPTZ;
    RETURN;
  END IF;

  IF ticket_row.organizer_id IS DISTINCT FROM selected_event.organizer_id
    OR NOT public.has_organizer_permission(ticket_row.organizer_id, 'checkin') THEN
    RAISE EXCEPTION 'You are not authorized to check in tickets for this event';
  END IF;

  IF ticket_row.status IN ('cancelled', 'used') THEN
    RETURN QUERY SELECT ticket_row.id, p_event_id, selected_event.title,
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
    RETURN QUERY SELECT ticket_row.id, p_event_id, selected_event.title,
      ticket_row.holder_name, ticket_row.ticket_name, 'cancelled'::TEXT, ticket_row.checked_in_at;
    RETURN;
  END IF;

  UPDATE public.tickets AS ticket
  SET status = 'used', checked_in_at = NOW()
  WHERE ticket.id = ticket_row.id AND ticket.status = 'valid'
  RETURNING ticket.checked_in_at INTO checked_row;

  IF NOT FOUND THEN
    RETURN QUERY SELECT ticket_row.id, p_event_id, selected_event.title,
      ticket_row.holder_name, ticket_row.ticket_name, 'used'::TEXT, ticket_row.checked_in_at;
    RETURN;
  END IF;

  RETURN QUERY SELECT ticket_row.id, p_event_id, selected_event.title,
    ticket_row.holder_name, ticket_row.ticket_name, 'valid'::TEXT, checked_row.checked_in_at;
END;
$$;

REVOKE ALL ON FUNCTION public.check_in_ticket(TEXT, UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.check_in_ticket(TEXT, UUID) TO authenticated;
COMMENT ON FUNCTION public.check_in_ticket(TEXT, UUID) IS
  'Validates tickets against the selected event and authorizes using that event’s organizer; rejects wrong-event scans without exposing holder data.';
