-- Enforce one ticket reservation per signed-in attendee and event.
-- Historical orders are left untouched; retrying the same checkout key is
-- still idempotent through the request key added in migration 107.

DO $$
BEGIN
  IF to_regprocedure('public.create_free_ticket_order(uuid,uuid,integer,text,text,uuid,text)') IS NULL
    OR to_regprocedure('public.create_free_ticket_order(uuid,uuid,integer,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Migration 107 reservation RPCs are required before migration 108';
  END IF;
  IF to_regclass('public.orders') IS NULL THEN
    RAISE EXCEPTION 'The orders table is required before migration 108';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'customer_id'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'event_id'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'total'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'status'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'payment_provider'
  ) THEN
    RAISE EXCEPTION 'Required order ownership, event, amount, or status fields are missing';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.qpassa_enforce_one_free_reservation_per_event()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.customer_id IS NULL OR NEW.event_id IS NULL
    OR NEW.total IS DISTINCT FROM 0
    OR COALESCE(NEW.status, '') NOT IN ('pending', 'confirmed') THEN
    RETURN NEW;
  END IF;

  -- Match the attendee/event advisory lock used by both reservation RPCs so
  -- simultaneous requests cannot pass the existence check together.
  PERFORM pg_advisory_xact_lock(hashtextextended(
    NEW.customer_id::TEXT || ':' || NEW.event_id::TEXT, 0
  ));

  IF EXISTS (
    SELECT 1
    FROM public.orders existing_order
    WHERE existing_order.customer_id = NEW.customer_id
      AND existing_order.event_id = NEW.event_id
      AND existing_order.id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'You have already reserved a free ticket for this event';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.qpassa_enforce_one_free_reservation_per_event()
  FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.qpassa_enforce_one_free_reservation_per_event() IS
  'Trigger-only guard preventing a second reservation when the attendee already has an order for the event.';

DROP TRIGGER IF EXISTS qpassa_one_free_reservation_per_event ON public.orders;
CREATE TRIGGER qpassa_one_free_reservation_per_event
BEFORE INSERT OR UPDATE OF status, total, payment_provider ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.qpassa_enforce_one_free_reservation_per_event();

-- Keep the original RPC signature for older app builds. It delegates to the
-- idempotent implementation; the trigger returns the same already-reserved
-- message if this attendee already has an order for the event.
CREATE OR REPLACE FUNCTION public.create_free_ticket_order(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER,
  p_holder_name TEXT,
  p_holder_email TEXT,
  p_holder_phone TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.create_free_ticket_order(
    p_event_id,
    p_ticket_tier_id,
    p_quantity,
    p_holder_name,
    p_holder_email,
    gen_random_uuid(),
    p_holder_phone
  );
$$;

REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, TEXT)
  TO authenticated;
REVOKE ALL ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT)
  TO authenticated;
COMMENT ON FUNCTION public.create_free_ticket_order(UUID, UUID, INTEGER, TEXT, TEXT, UUID, TEXT) IS
  'Issues at most one free ticket per attendee and event. A unique request key keeps retries of that reservation idempotent.';
