-- STAGING ONLY: static authorization assertions for migration 098.
-- Executes no fixtures or DML. Roll back after all assertions.
BEGIN;
DO $$
DECLARE missing UUID;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname='get_public_event_ticket_agents'
  ) THEN RAISE EXCEPTION 'Public agent discovery RPC is missing'; END IF;

  IF has_function_privilege('authenticated','public.create_ticket_order(uuid,uuid,jsonb,integer,integer,integer,text,text,text,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.create_pending_ticket_order(uuid,uuid,jsonb,text,text,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.complete_test_ticket_order(uuid,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.confirm_paid_ticket_order(uuid,text,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.record_organizer_ticket_sale(uuid,uuid,integer,text,text,text,integer)','EXECUTE')
  THEN RAISE EXCEPTION 'A legacy direct or organizer-paid sale RPC remains executable'; END IF;

  IF NOT has_function_privilege('authenticated','public.record_agent_manual_sale(uuid,uuid,integer,text,text,text,text,boolean,uuid,text)','EXECUTE')
  THEN RAISE EXCEPTION 'Authorized agent manual sale RPC is missing'; END IF;

  IF has_table_privilege('authenticated','public.orders','INSERT')
     OR has_table_privilege('authenticated','public.orders','UPDATE')
     OR has_table_privilege('authenticated','public.tickets','INSERT')
     OR has_table_privilege('authenticated','public.payment_attempts','INSERT')
     OR has_table_privilege('authenticated','public.payment_attempts','UPDATE')
  THEN RAISE EXCEPTION 'Authenticated role has direct financial/ticket mutation privileges'; END IF;
END $$;
ROLLBACK;
