-- QPassa Phase 9 catalog and accounting-invariant checks.
-- Prepared only. Run against disposable staging after migrations through 096.
-- This script does not create fixtures and has NOT been executed in this audit.

DO $$
DECLARE
  missing_object TEXT;
BEGIN
  SELECT required.signature INTO missing_object
  FROM (VALUES
    ('public.request_agent_withdrawal(integer,text,text,uuid)'),
    ('public.cancel_agent_withdrawal(uuid)'),
    ('public.review_agent_withdrawal(uuid,text,text)'),
    ('public.begin_agent_withdrawal_payout(uuid,uuid)'),
    ('public.record_agent_withdrawal_payout_failure(uuid,uuid,text,text)'),
    ('public.confirm_agent_withdrawal_payout(uuid,uuid,text)')
  ) AS required(signature)
  WHERE to_regprocedure(required.signature) IS NULL
  LIMIT 1;
  IF missing_object IS NOT NULL THEN RAISE EXCEPTION 'Missing Phase 9 function: %', missing_object; END IF;

  IF NOT has_function_privilege('authenticated', 'public.request_agent_withdrawal(integer,text,text,uuid)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.cancel_agent_withdrawal(uuid)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.review_agent_withdrawal(uuid,text,text)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.begin_agent_withdrawal_payout(uuid,uuid)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.record_agent_withdrawal_payout_failure(uuid,uuid,text,text)', 'EXECUTE')
    OR NOT has_function_privilege('authenticated', 'public.confirm_agent_withdrawal_payout(uuid,uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Required authenticated RPC grants are missing';
  END IF;
  IF has_function_privilege('anon', 'public.request_agent_withdrawal(integer,text,text,uuid)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.review_agent_withdrawal(uuid,text,text)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.begin_agent_withdrawal_payout(uuid,uuid)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.record_agent_withdrawal_payout_failure(uuid,uuid,text,text)', 'EXECUTE')
    OR has_function_privilege('anon', 'public.confirm_agent_withdrawal_payout(uuid,uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous execution is enabled for a protected withdrawal RPC';
  END IF;

  IF has_table_privilege('authenticated', 'public.agent_withdrawals', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_withdrawals', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawals', 'DELETE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'DELETE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_events', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_events', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_events', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated direct write access remains on protected agent withdrawal tables';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public' AND indexname = 'agent_withdrawals_client_request_unique'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public' AND indexname = 'agent_withdrawal_one_confirmed_payout'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public' AND indexname = 'commission_ledger_payout_allocation_unique'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname = 'public' AND indexname = 'agent_withdrawal_one_active_payout_attempt'
  ) THEN
    RAISE EXCEPTION 'A required withdrawal/payout idempotency index is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawals'
      AND policyname = 'agent_withdrawals_agent_read' AND cmd = 'SELECT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawals'
      AND policyname = 'agent_withdrawals_admin_read' AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'Agent/admin scoped withdrawal read policies are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawal_payout_attempts'
      AND policyname = 'agent_withdrawal_attempts_agent_read' AND cmd = 'SELECT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawal_payout_attempts'
      AND policyname = 'agent_withdrawal_attempts_admin_read' AND cmd = 'SELECT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawal_events'
      AND policyname = 'agent_withdrawal_events_agent_read' AND cmd = 'SELECT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public' AND tablename = 'agent_withdrawal_events'
      AND policyname = 'agent_withdrawal_events_admin_read' AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'Agent/admin scoped payout attempt or event read policies are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'agent_withdrawal_payout_attempts'
      AND t.tgname = 'agent_withdrawal_attempt_terminal_transition_guard' AND NOT t.tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'agent_withdrawal_events'
      AND t.tgname = 'agent_withdrawal_events_append_only' AND NOT t.tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'refund_requests'
      AND t.tgname = 'guard_agent_refund_during_payout_attempt_trigger' AND NOT t.tgisinternal
  ) THEN
    RAISE EXCEPTION 'Payout-attempt transition, append-only audit, or refund-lock trigger is missing';
  END IF;
END $$;

DO $$
DECLARE
  invalid_paid UUID;
  invalid_attempt UUID;
  invalid_allocation UUID;
  duplicate_reference TEXT;
  overdrawn_commission UUID;
BEGIN
  -- Migration 096 stops if any historical paid row exists, so every paid row
  -- after deployment must have one successful attempt and a matching debit.
  SELECT w.id INTO invalid_paid
  FROM public.agent_withdrawals w
  WHERE w.status = 'paid'
    AND (
      NOT EXISTS (
        SELECT 1 FROM public.agent_withdrawal_payout_attempts a
        WHERE a.withdrawal_id = w.id AND a.outcome = 'confirmed'
          AND a.amount = w.amount AND NULLIF(BTRIM(a.payout_reference), '') IS NOT NULL
          AND (SELECT COALESCE(-SUM(cl.amount), 0)
               FROM public.commission_ledger cl
               WHERE cl.withdrawal_id = w.id AND cl.entry_type = 'withdrawal'
                 AND cl.payout_attempt_id = a.id) = w.amount
      )
    )
  LIMIT 1;
  IF invalid_paid IS NOT NULL THEN
    RAISE EXCEPTION 'Confirmed withdrawal % is missing a matching payout attempt/debit', invalid_paid;
  END IF;

  SELECT a.id INTO invalid_attempt
  FROM public.agent_withdrawal_payout_attempts a
  JOIN public.agent_withdrawals w ON w.id = a.withdrawal_id
    WHERE (a.outcome = 'started' AND w.status <> 'processing')
      OR (a.outcome = 'confirmed' AND (w.status <> 'paid' OR a.amount <> w.amount))
     OR (a.outcome = 'failed' AND w.status = 'paid'
         AND NOT EXISTS (
           SELECT 1 FROM public.agent_withdrawal_payout_attempts success
           WHERE success.withdrawal_id = w.id AND success.outcome = 'confirmed'
         ))
  LIMIT 1;
  IF invalid_attempt IS NOT NULL THEN RAISE EXCEPTION 'Payout attempt % conflicts with withdrawal status', invalid_attempt; END IF;

  SELECT cl.id INTO invalid_allocation
  FROM public.commission_ledger cl
  LEFT JOIN public.agent_withdrawal_payout_attempts a ON a.id = cl.payout_attempt_id
  LEFT JOIN public.agent_withdrawals w ON w.id = cl.withdrawal_id
  WHERE cl.entry_type = 'withdrawal'
    AND (cl.amount >= 0 OR cl.commission_id IS NULL OR cl.withdrawal_id IS NULL
      OR cl.payout_attempt_id IS NULL OR a.outcome IS DISTINCT FROM 'confirmed'
      OR a.withdrawal_id IS DISTINCT FROM cl.withdrawal_id
      OR w.id IS NULL OR w.status <> 'paid'
      OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id)
  LIMIT 1;
  IF invalid_allocation IS NOT NULL THEN RAISE EXCEPTION 'Withdrawal ledger allocation % is not linked to a confirmed payout', invalid_allocation; END IF;

  SELECT a.id INTO invalid_attempt
  FROM public.agent_withdrawal_payout_attempts a
  JOIN public.commission_ledger cl ON cl.payout_attempt_id = a.id
  WHERE a.outcome = 'failed' AND cl.entry_type = 'withdrawal'
  LIMIT 1;
  IF invalid_attempt IS NOT NULL THEN RAISE EXCEPTION 'Failed payout attempt % has a commission debit', invalid_attempt; END IF;

  SELECT payout_reference INTO duplicate_reference
  FROM public.agent_withdrawal_payout_attempts
  WHERE outcome = 'confirmed'
  GROUP BY payout_reference HAVING COUNT(*) > 1 LIMIT 1;
  IF duplicate_reference IS NOT NULL THEN RAISE EXCEPTION 'Payout reference % is not unique', duplicate_reference; END IF;

  -- A negative balance on an individual commission is a recovery-review item;
  -- it must not be offset against a different commission automatically.
  SELECT c.id INTO overdrawn_commission
  FROM public.commissions c
  LEFT JOIN public.commission_ledger cl
    ON cl.commission_id = c.id AND cl.entry_type IN ('reversal', 'withdrawal')
  GROUP BY c.id, c.amount
  HAVING c.amount + COALESCE(SUM(cl.amount), 0) < 0
  LIMIT 1;
  -- This can be legitimate after a post-payout refund. It is intentionally not
  -- raised as an error; the report query below exposes it for finance review.
  RAISE NOTICE 'First commission with a post-payout recovery balance (if any): %', overdrawn_commission;
END $$;

-- Informational audit: after migration 096, all paid rows should be confirmed.
SELECT w.id, w.agent_user_id, w.amount, w.status, w.processed_at,
       COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'withdrawal'), 0) AS withdrawal_ledger_total,
       COUNT(DISTINCT a.id) FILTER (WHERE a.outcome = 'confirmed') AS confirmed_attempts,
       COUNT(DISTINCT e.id) FILTER (WHERE e.action = 'payout_confirmed') AS confirmation_events
FROM public.agent_withdrawals w
LEFT JOIN public.commission_ledger cl ON cl.withdrawal_id = w.id
LEFT JOIN public.agent_withdrawal_payout_attempts a ON a.withdrawal_id = w.id
LEFT JOIN public.agent_withdrawal_events e ON e.withdrawal_id = w.id
WHERE w.status = 'paid'
GROUP BY w.id, w.agent_user_id, w.amount, w.status, w.processed_at
ORDER BY w.processed_at, w.id;

-- Informational report: residual recovery is per commission only. Do not net it
-- against another/future commission without a separately approved policy.
SELECT c.agent_user_id, c.organizer_id, c.id AS commission_id,
       c.amount + COALESCE(SUM(cl.amount), 0) AS commission_residual,
       GREATEST(0, -(c.amount + COALESCE(SUM(cl.amount), 0))) AS recovery_review_amount
FROM public.commissions c
LEFT JOIN public.commission_ledger cl
  ON cl.commission_id = c.id AND cl.entry_type IN ('reversal', 'withdrawal')
GROUP BY c.agent_user_id, c.organizer_id, c.id, c.amount
HAVING c.amount + COALESCE(SUM(cl.amount), 0) < 0
ORDER BY c.agent_user_id, c.id;
