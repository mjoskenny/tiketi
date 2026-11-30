-- QPassa Phase 7 catalog and ledger invariant checks.
-- Run only against staging after migrations 060, 066, 090, 093, 094, and 095.
-- This is not a substitute for the authenticated behavioral/concurrency matrix
-- in phase7_refund_aware_agent_commissions.md.

DO $$
DECLARE
  missing_columns TEXT;
BEGIN
  SELECT string_agg(required.table_name || '.' || required.column_name, ', ' ORDER BY required.table_name, required.column_name)
  INTO missing_columns
  FROM (VALUES
    ('commission_ledger', 'refund_request_id'),
    ('commission_ledger', 'refund_transaction_id'),
    ('commission_ledger', 'refund_reference'),
    ('commission_ledger', 'refunded_ticket_quantity'),
    ('commission_ledger', 'cumulative_refunded_ticket_quantity'),
    ('commission_ledger', 'sale_amount_snapshot'),
    ('commission_ledger', 'commission_amount_snapshot'),
    ('commission_ledger', 'commission_rate_snapshot'),
    ('commission_ledger', 'actor_user_id'),
    ('commission_ledger', 'refund_processed_at')
  ) AS required(table_name, column_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name = required.table_name
      AND c.column_name = required.column_name
  );
  IF missing_columns IS NOT NULL THEN RAISE EXCEPTION 'Missing Phase 7 columns: %', missing_columns; END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public' AND indexname = 'commission_ledger_refund_request_unique'
  ) THEN RAISE EXCEPTION 'Refund request idempotency index is missing'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'refund_requests'
      AND t.tgname = 'record_processed_refund_transaction_on_request'
      AND NOT t.tgisinternal
  ) THEN RAISE EXCEPTION 'Existing processed-refund trigger is missing'; END IF;

  IF has_table_privilege('authenticated', 'public.refund_requests', 'INSERT')
    OR has_table_privilege('authenticated', 'public.refund_requests', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.refund_requests', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated users can mutate refund requests directly';
  END IF;
  IF has_table_privilege('authenticated', 'public.commissions', 'INSERT')
    OR has_table_privilege('authenticated', 'public.commissions', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.commissions', 'DELETE')
    OR has_table_privilege('authenticated', 'public.commission_ledger', 'INSERT')
    OR has_table_privilege('authenticated', 'public.commission_ledger', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.commission_ledger', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated users can mutate commission records directly';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.review_ticket_refund(uuid,text,text)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.admin_review_ticket_refund(uuid,text,text)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.admin_review_ticket_refund(uuid,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Refund RPC grants are not correctly restricted';
  END IF;
  IF has_function_privilege('authenticated', 'public.apply_agent_commission_refund(uuid)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.apply_agent_commission_refund(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Internal commission refund helper is executable by clients';
  END IF;
END $$;

DO $$
DECLARE
  over_reversed UUID;
  missing_refund_link UUID;
  invalid_refund_link UUID;
  snapshot_mismatch UUID;
  stale_sale_status UUID;
BEGIN
  SELECT c.id INTO over_reversed
  FROM public.commissions c
  LEFT JOIN public.commission_ledger cl
    ON cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
  GROUP BY c.id, c.amount
  HAVING COALESCE(-SUM(cl.amount), 0) > c.amount
  LIMIT 1;
  IF over_reversed IS NOT NULL THEN RAISE EXCEPTION 'Commission % has reversals exceeding its original amount', over_reversed; END IF;

  SELECT rr.id INTO missing_refund_link
  FROM public.refund_requests rr
  JOIN public.agent_sales s ON s.order_id = rr.order_id
  JOIN public.commissions c ON c.sale_id = s.id
  LEFT JOIN public.commission_ledger cl ON cl.refund_request_id = rr.id
  WHERE rr.status = 'processed' AND rr.ticket_id IS NOT NULL AND cl.id IS NULL
  LIMIT 1;
  IF missing_refund_link IS NOT NULL THEN RAISE EXCEPTION 'Processed agent refund % has no commission ledger entry', missing_refund_link; END IF;

  SELECT cl.refund_request_id INTO invalid_refund_link
  FROM public.commission_ledger cl
  LEFT JOIN public.refund_requests rr ON rr.id = cl.refund_request_id
  WHERE cl.refund_request_id IS NOT NULL
    AND (rr.id IS NULL OR rr.status <> 'processed' OR cl.entry_type <> 'reversal')
  LIMIT 1;
  IF invalid_refund_link IS NOT NULL THEN RAISE EXCEPTION 'Refund ledger row % is not linked to a processed reversal', invalid_refund_link; END IF;

  SELECT cl.refund_request_id INTO snapshot_mismatch
  FROM public.commission_ledger cl
  JOIN public.commissions c ON c.id = cl.commission_id
  JOIN public.agent_sales s ON s.id = c.sale_id
  JOIN public.orders o ON o.id = s.order_id
  WHERE cl.refund_request_id IS NOT NULL
    AND (cl.commission_amount_snapshot IS DISTINCT FROM c.amount
      OR cl.commission_rate_snapshot IS DISTINCT FROM c.rate
      OR cl.sale_amount_snapshot IS DISTINCT FROM o.subtotal
      OR cl.refunded_ticket_quantity <> 1
      OR cl.cumulative_refunded_ticket_quantity < 1)
  LIMIT 1;
  IF snapshot_mismatch IS NOT NULL THEN RAISE EXCEPTION 'Refund ledger snapshots are inconsistent for request %', snapshot_mismatch; END IF;

  SELECT s.id INTO stale_sale_status
  FROM public.agent_sales s
  JOIN public.refund_requests rr ON rr.order_id = s.order_id AND rr.status = 'processed' AND rr.ticket_id IS NOT NULL
  WHERE s.status = 'paid'
  GROUP BY s.id, s.quantity
  HAVING COUNT(DISTINCT rr.ticket_id) >= s.quantity
  LIMIT 1;
  IF stale_sale_status IS NOT NULL THEN RAISE EXCEPTION 'Fully refunded agent sale % is not marked refunded', stale_sale_status; END IF;
END $$;

SELECT
  c.id AS commission_id,
  c.amount AS original_commission_amount,
  COALESCE(-SUM(cl.amount) FILTER (WHERE cl.entry_type = 'reversal' AND cl.amount < 0), 0)::INTEGER AS total_reversed,
  GREATEST(0, c.amount + COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'reversal' AND cl.amount < 0), 0))::INTEGER AS net_commission
FROM public.commissions c
LEFT JOIN public.commission_ledger cl ON cl.commission_id = c.id
GROUP BY c.id, c.amount
ORDER BY c.created_at DESC;
