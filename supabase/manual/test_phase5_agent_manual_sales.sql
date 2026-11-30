-- STAGING ONLY. Run after applying migrations 088-094 to a dedicated staging DB.
-- This script performs catalog/grant assertions only; use the companion scenario
-- matrix for authenticated transaction and concurrency tests. It changes no data.
BEGIN;

DO $$
DECLARE
  missing_functions TEXT;
BEGIN
  SELECT string_agg(required.function_name, ', ' ORDER BY required.function_name)
  INTO missing_functions
  FROM (VALUES
    ('quote_agent_manual_sale'),
    ('record_agent_manual_sale'),
    ('claim_my_agent_manual_tickets'),
    ('get_agent_cash_reconciliation'),
    ('record_agent_cash_handover')
  ) AS required(function_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = required.function_name
  );
  IF missing_functions IS NOT NULL THEN
    RAISE EXCEPTION 'Missing Phase 5 RPCs: %', missing_functions;
  END IF;
END $$;

DO $$
DECLARE
  unsafe_grants INTEGER;
  missing_columns TEXT;
BEGIN
  SELECT COUNT(*) INTO unsafe_grants
  FROM information_schema.routine_privileges rp
  WHERE rp.specific_schema = 'public'
    AND rp.routine_name IN (
      'quote_agent_manual_sale', 'record_agent_manual_sale',
      'claim_my_agent_manual_tickets',
      'get_agent_cash_reconciliation', 'record_agent_cash_handover'
    )
    AND rp.grantee IN ('PUBLIC', 'anon');
  IF unsafe_grants > 0 THEN RAISE EXCEPTION 'An agent manual-sales RPC is executable by PUBLIC or anon'; END IF;

  IF has_function_privilege('authenticated', 'public.create_agent_sale_idempotent(uuid,uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Legacy gateway-dependent agent sale creation is still executable';
  END IF;

  SELECT string_agg(required.column_name, ', ' ORDER BY required.column_name)
  INTO missing_columns
  FROM (VALUES
    ('payment_attempts', 'manual_collected_by'),
    ('payment_attempts', 'manual_collected_at'),
    ('payment_attempts', 'manual_audit_metadata'),
    ('agent_cash_handovers', 'client_request_id'),
    ('agent_sales', 'client_request_id'),
    ('agent_sales', 'commission_rate_snapshot')
  ) AS required(table_name, column_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name = required.table_name
      AND c.column_name = required.column_name
  );
  IF missing_columns IS NOT NULL THEN RAISE EXCEPTION 'Missing Phase 5 columns: %', missing_columns; END IF;

  IF has_table_privilege('authenticated', 'public.payment_attempts', 'UPDATE') THEN
    RAISE EXCEPTION 'Authenticated users can update payment attempts directly';
  END IF;
  IF has_table_privilege('authenticated', 'public.agent_cash_handovers', 'INSERT') THEN
    RAISE EXCEPTION 'Authenticated users can insert cash handovers directly';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.quote_agent_manual_sale(uuid,uuid,integer)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.record_agent_manual_sale(uuid,uuid,integer,text,text,text,text,boolean,uuid,text)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.claim_my_agent_manual_tickets()', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.get_agent_cash_reconciliation(uuid)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.record_agent_cash_handover(uuid,uuid,uuid,integer,uuid,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Authenticated execution grants are missing for one or more Phase 5 RPCs';
  END IF;
END $$;

DO $$
DECLARE
  missing_objects TEXT;
  unsafe_functions TEXT;
  unsecured_tables TEXT;
BEGIN
  SELECT string_agg(required.object_name, ', ' ORDER BY required.object_name)
  INTO missing_objects
  FROM (VALUES
    ('agent_sales_client_request_id_unique'),
    ('commission_ledger_idempotency_key_unique'),
    ('agent_cash_handovers_request_unique')
  ) AS required(object_name)
  WHERE to_regclass('public.' || required.object_name) IS NULL;
  IF missing_objects IS NOT NULL THEN
    RAISE EXCEPTION 'Missing idempotency indexes: %', missing_objects;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    WHERE t.tgrelid = 'public.orders'::regclass AND NOT t.tgisinternal
      AND t.tgname = 'create_order_transaction_on_order' AND t.tgenabled IN ('O', 'A')
  ) THEN RAISE EXCEPTION 'Order-to-transaction trigger is missing'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    WHERE t.tgrelid = 'public.orders'::regclass AND NOT t.tgisinternal
      AND t.tgname = 'record_agent_sale_after_payment_on_order' AND t.tgenabled IN ('O', 'A')
  ) THEN RAISE EXCEPTION 'Agent commission/refund trigger is missing'; END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes i
    WHERE i.schemaname = 'public' AND i.tablename = 'tickets'
      AND i.indexdef ILIKE '%UNIQUE%' AND i.indexdef ILIKE '%(qr_code)%'
  ) THEN RAISE EXCEPTION 'Ticket QR codes are not protected by a unique index'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes i
    WHERE i.schemaname = 'public' AND i.tablename = 'commissions'
      AND i.indexdef ILIKE '%UNIQUE%' AND i.indexdef ILIKE '%(sale_id)%'
  ) THEN RAISE EXCEPTION 'Commission rows are not unique per agent sale'; END IF;

  SELECT string_agg(p.proname, ', ' ORDER BY p.proname)
  INTO unsafe_functions
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN (
      'quote_agent_manual_sale', 'record_agent_manual_sale',
      'claim_my_agent_manual_tickets',
      'get_agent_cash_reconciliation', 'record_agent_cash_handover'
    )
    AND (NOT p.prosecdef OR NOT EXISTS (
      SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::TEXT[])) AS setting
      WHERE setting = 'search_path=public, pg_temp'
    ));
  IF unsafe_functions IS NOT NULL THEN
    RAISE EXCEPTION 'RPCs must be SECURITY DEFINER with a fixed search_path: %', unsafe_functions;
  END IF;

  SELECT string_agg(required.table_name, ', ' ORDER BY required.table_name)
  INTO unsecured_tables
  FROM (VALUES ('payment_attempts'), ('agent_cash_handovers')) AS required(table_name)
  WHERE NOT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = required.table_name AND c.relrowsecurity
  );
  IF unsecured_tables IS NOT NULL THEN
    RAISE EXCEPTION 'RLS is not enabled on: %', unsecured_tables;
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies p
    WHERE p.schemaname = 'public'
      AND p.tablename IN ('agent_sales', 'commissions', 'commission_ledger', 'agent_cash_handovers')
      AND p.cmd IN ('ALL', 'INSERT', 'UPDATE', 'DELETE')
      AND (p.roles @> ARRAY['authenticated']::NAME[] OR p.roles @> ARRAY['public']::NAME[])
  ) THEN RAISE EXCEPTION 'A client role has a direct write policy on agent financial records'; END IF;

  IF has_table_privilege('authenticated', 'public.payment_attempts', 'INSERT')
    OR has_table_privilege('authenticated', 'public.payment_attempts', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.payment_attempts', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated users can mutate payment attempts directly';
  END IF;
  IF has_table_privilege('authenticated', 'public.agent_cash_handovers', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_cash_handovers', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_cash_handovers', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated users can mutate cash handovers directly';
  END IF;
END $$;

ROLLBACK;
