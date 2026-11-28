-- QPassa Phase 9: auditable, refund-aware agent withdrawal lifecycle.
-- Prepared only. Do not apply until migration history and legacy paid withdrawals
-- have been reconciled in disposable staging. This migration preserves all rows.

DO $$
DECLARE
  historical_paid UUID;
  unresolved_processing UUID;
  malformed_ledger UUID;
BEGIN
  -- The legacy schema has neither payout-attempt rows nor a separate transfer
  -- receipt field. Do not fabricate these records during a schema migration.
  SELECT w.id INTO historical_paid
  FROM public.agent_withdrawals w
  WHERE w.status = 'paid'
  LIMIT 1;
  IF historical_paid IS NOT NULL THEN
    RAISE EXCEPTION 'Historical paid agent withdrawal % requires manual evidence reconciliation; migration 096 will not fabricate a payout attempt or receipt', historical_paid;
  END IF;

  -- The prior workflow had no attempt/receipt record. A legacy processing row
  -- may already have been paid externally, so it must be reconciled before a
  -- new attempt can be safely started.
  SELECT w.id INTO unresolved_processing
  FROM public.agent_withdrawals w
  WHERE w.status = 'processing'
  LIMIT 1;
  IF unresolved_processing IS NOT NULL THEN
    RAISE EXCEPTION 'Historical processing agent withdrawal % has an unknown external outcome; reconcile it before migration 096', unresolved_processing;
  END IF;

  -- A pre-existing debit against a non-paid, mismatched, or unattributed row
  -- is likewise not normalized automatically.
  SELECT cl.id INTO malformed_ledger
  FROM public.commission_ledger cl
  LEFT JOIN public.agent_withdrawals w ON w.id = cl.withdrawal_id
  LEFT JOIN public.commissions c ON c.id = cl.commission_id
  WHERE cl.entry_type = 'withdrawal'
    AND (cl.withdrawal_id IS NULL OR cl.commission_id IS NULL OR cl.amount >= 0
      OR w.id IS NULL OR w.status <> 'paid'
      OR c.id IS NULL
      OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id
      OR c.agent_user_id IS DISTINCT FROM w.agent_user_id)
  LIMIT 1;
  IF malformed_ledger IS NOT NULL THEN
    RAISE EXCEPTION 'Existing withdrawal ledger row % is inconsistent; reconcile it before Phase 9', malformed_ledger;
  END IF;
END;
$$;

ALTER TABLE public.agent_withdrawals
  ADD COLUMN IF NOT EXISTS client_request_id UUID,
  ADD COLUMN IF NOT EXISTS processed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS note TEXT;

ALTER TABLE public.agent_withdrawals
  DROP CONSTRAINT IF EXISTS agent_withdrawals_status_check,
  ADD CONSTRAINT agent_withdrawals_status_check
    CHECK (status IN ('requested', 'processing', 'paid', 'rejected', 'cancelled'));

CREATE UNIQUE INDEX IF NOT EXISTS agent_withdrawals_client_request_unique
  ON public.agent_withdrawals (agent_user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS agent_withdrawals_status_requested_idx
  ON public.agent_withdrawals (status, requested_at DESC);

CREATE TABLE IF NOT EXISTS public.agent_withdrawal_payout_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  withdrawal_id UUID NOT NULL REFERENCES public.agent_withdrawals(id) ON DELETE RESTRICT,
  attempt_key UUID NOT NULL,
  outcome TEXT NOT NULL CHECK (outcome IN ('started', 'failed', 'confirmed')),
  amount INTEGER NOT NULL CHECK (amount > 0),
  payout_reference TEXT,
  failure_reason TEXT,
  actor_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT agent_withdrawal_attempt_result_check CHECK (
    (outcome = 'started' AND failure_reason IS NULL)
    OR (outcome = 'confirmed' AND NULLIF(BTRIM(payout_reference), '') IS NOT NULL AND failure_reason IS NULL)
    OR (outcome = 'failed' AND NULLIF(BTRIM(failure_reason), '') IS NOT NULL)
  ),
  CONSTRAINT agent_withdrawal_attempt_key_unique UNIQUE (withdrawal_id, attempt_key)
);
CREATE UNIQUE INDEX IF NOT EXISTS agent_withdrawal_one_confirmed_payout
  ON public.agent_withdrawal_payout_attempts (withdrawal_id)
  WHERE outcome = 'confirmed';
CREATE UNIQUE INDEX IF NOT EXISTS agent_withdrawal_one_active_payout_attempt
  ON public.agent_withdrawal_payout_attempts (withdrawal_id)
  WHERE outcome = 'started';
CREATE UNIQUE INDEX IF NOT EXISTS agent_withdrawal_payout_reference_unique
  ON public.agent_withdrawal_payout_attempts (payout_reference)
  WHERE outcome = 'confirmed';
CREATE INDEX IF NOT EXISTS agent_withdrawal_attempts_created_idx
  ON public.agent_withdrawal_payout_attempts (withdrawal_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.agent_withdrawal_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  withdrawal_id UUID NOT NULL REFERENCES public.agent_withdrawals(id) ON DELETE RESTRICT,
  actor_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  action TEXT NOT NULL CHECK (action IN (
    'requested', 'processing', 'rejected', 'cancelled',
    'payout_started', 'payout_failed', 'payout_confirmed'
  )),
  previous_status TEXT,
  new_status TEXT,
  payout_attempt_id UUID REFERENCES public.agent_withdrawal_payout_attempts(id) ON DELETE RESTRICT,
  metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS agent_withdrawal_events_withdrawal_created_idx
  ON public.agent_withdrawal_events (withdrawal_id, created_at, id);

ALTER TABLE public.commission_ledger
  ADD COLUMN IF NOT EXISTS payout_attempt_id UUID
    REFERENCES public.agent_withdrawal_payout_attempts(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS commission_ledger_payout_allocation_unique
  ON public.commission_ledger (payout_attempt_id, commission_id)
  WHERE payout_attempt_id IS NOT NULL AND commission_id IS NOT NULL;

-- A refund reversal must not lower an agent's allocable balance after a payout
-- has been claimed but before its external outcome is known. The shared lock
-- orders a refund against attempt creation; an active attempt blocks processing
-- until the provider outcome is reconciled.
CREATE OR REPLACE FUNCTION public.guard_agent_refund_during_payout_attempt()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  target_agent_user_id UUID;
BEGIN
  IF NEW.status <> 'processed' OR OLD.status IS NOT DISTINCT FROM NEW.status THEN
    RETURN NEW;
  END IF;
  SELECT s.agent_user_id INTO target_agent_user_id
  FROM public.agent_sales s
  WHERE s.order_id = NEW.order_id;
  IF NOT FOUND THEN RETURN NEW; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(target_agent_user_id::TEXT, 0));
  IF EXISTS (
    SELECT 1 FROM public.agent_withdrawals w
    JOIN public.agent_withdrawal_payout_attempts a ON a.withdrawal_id = w.id
    WHERE w.agent_user_id = target_agent_user_id AND a.outcome = 'started'
  ) THEN
    RAISE EXCEPTION 'Resolve the active agent payout attempt before processing this refund';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_agent_refund_during_payout_attempt() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_agent_refund_during_payout_attempt_trigger ON public.refund_requests;
CREATE TRIGGER guard_agent_refund_during_payout_attempt_trigger
BEFORE UPDATE OF status ON public.refund_requests
FOR EACH ROW EXECUTE FUNCTION public.guard_agent_refund_during_payout_attempt();

ALTER TABLE public.agent_withdrawal_payout_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_withdrawal_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "agent_withdrawal_attempts_agent_read" ON public.agent_withdrawal_payout_attempts;
CREATE POLICY "agent_withdrawal_attempts_agent_read"
ON public.agent_withdrawal_payout_attempts FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.agent_withdrawals w
  WHERE w.id = agent_withdrawal_payout_attempts.withdrawal_id
    AND w.agent_user_id = auth.uid()
));
DROP POLICY IF EXISTS "agent_withdrawal_attempts_admin_read" ON public.agent_withdrawal_payout_attempts;
CREATE POLICY "agent_withdrawal_attempts_admin_read"
ON public.agent_withdrawal_payout_attempts FOR SELECT TO authenticated
USING (public.has_platform_permission('finance.withdrawals.view'));

DROP POLICY IF EXISTS "agent_withdrawal_events_agent_read" ON public.agent_withdrawal_events;
CREATE POLICY "agent_withdrawal_events_agent_read"
ON public.agent_withdrawal_events FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.agent_withdrawals w
  WHERE w.id = agent_withdrawal_events.withdrawal_id
    AND w.agent_user_id = auth.uid()
));
DROP POLICY IF EXISTS "agent_withdrawal_events_admin_read" ON public.agent_withdrawal_events;
CREATE POLICY "agent_withdrawal_events_admin_read"
ON public.agent_withdrawal_events FOR SELECT TO authenticated
USING (public.has_platform_permission('finance.withdrawals.view'));

DROP POLICY IF EXISTS "withdrawals_agent_read_insert" ON public.agent_withdrawals;
DROP POLICY IF EXISTS "withdrawals_agent_request" ON public.agent_withdrawals;
DROP POLICY IF EXISTS "agent_withdrawals_agent_read" ON public.agent_withdrawals;
DROP POLICY IF EXISTS "agent_withdrawals_admin_read" ON public.agent_withdrawals;
CREATE POLICY "agent_withdrawals_agent_read"
ON public.agent_withdrawals FOR SELECT TO authenticated
USING (agent_user_id = auth.uid());
CREATE POLICY "agent_withdrawals_admin_read"
ON public.agent_withdrawals FOR SELECT TO authenticated
USING (public.has_platform_permission('finance.withdrawals.view'));

REVOKE ALL ON TABLE public.agent_withdrawals FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.agent_withdrawals TO authenticated;
REVOKE ALL ON TABLE public.agent_withdrawal_payout_attempts FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.agent_withdrawal_payout_attempts TO authenticated;
REVOKE ALL ON TABLE public.agent_withdrawal_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.agent_withdrawal_events TO authenticated;

CREATE OR REPLACE FUNCTION public.reject_agent_withdrawal_audit_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_TABLE_NAME = 'agent_withdrawal_payout_attempts' AND TG_OP = 'UPDATE' THEN
    IF OLD.outcome <> 'started'
      OR NEW.outcome NOT IN ('failed', 'confirmed')
      OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.withdrawal_id IS DISTINCT FROM OLD.withdrawal_id
      OR NEW.attempt_key IS DISTINCT FROM OLD.attempt_key
      OR NEW.amount IS DISTINCT FROM OLD.amount
      OR NEW.actor_user_id IS DISTINCT FROM OLD.actor_user_id
      OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Only a started payout attempt may transition once to failed or confirmed';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'Agent withdrawal audit records are append-only';
END;
$$;
REVOKE ALL ON FUNCTION public.reject_agent_withdrawal_audit_mutation() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS agent_withdrawal_attempts_append_only ON public.agent_withdrawal_payout_attempts;
CREATE TRIGGER agent_withdrawal_attempt_terminal_transition_guard
BEFORE UPDATE OR DELETE ON public.agent_withdrawal_payout_attempts
FOR EACH ROW EXECUTE FUNCTION public.reject_agent_withdrawal_audit_mutation();
DROP TRIGGER IF EXISTS agent_withdrawal_events_append_only ON public.agent_withdrawal_events;
CREATE TRIGGER agent_withdrawal_events_append_only
BEFORE UPDATE OR DELETE ON public.agent_withdrawal_events
FOR EACH ROW EXECUTE FUNCTION public.reject_agent_withdrawal_audit_mutation();

-- Keep the existing RPC name, but require a stable client key. The frontend
-- must send one UUID per logical request and reuse it for transport retries.
DROP FUNCTION IF EXISTS public.request_agent_withdrawal(INTEGER, TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.request_agent_withdrawal(
  p_amount INTEGER,
  p_payment_method TEXT,
  p_payment_reference TEXT,
  p_client_request_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_id UUID;
  existing_row public.agent_withdrawals%ROWTYPE;
  available_balance BIGINT;
  reserved_amount BIGINT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'You must be signed in'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Withdrawal amount must be greater than zero'; END IF;
  IF p_payment_method NOT IN ('mobile_money', 'bank') THEN RAISE EXCEPTION 'Invalid payment method'; END IF;
  IF NULLIF(BTRIM(COALESCE(p_payment_reference, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Enter the payout destination for this withdrawal';
  END IF;
  IF p_client_request_id IS NULL THEN RAISE EXCEPTION 'A withdrawal retry key is required'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT, 0));

  SELECT * INTO existing_row
  FROM public.agent_withdrawals
  WHERE agent_user_id = auth.uid() AND client_request_id = p_client_request_id;
  IF FOUND THEN
    IF existing_row.amount <> p_amount
      OR existing_row.payment_method <> p_payment_method
      OR existing_row.payment_reference IS DISTINCT FROM NULLIF(BTRIM(COALESCE(p_payment_reference, '')), '') THEN
      RAISE EXCEPTION 'Withdrawal retry key was already used with a different request';
    END IF;
    RETURN existing_row.id;
  END IF;

  PERFORM public.release_matured_agent_commissions();

  SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0))), 0)
  INTO available_balance
  FROM public.commissions c
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS reversed_amount
    FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
  ) r ON TRUE
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS paid_amount
    FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
  ) p ON TRUE
  WHERE c.agent_user_id = auth.uid() AND c.status = 'available';

  SELECT COALESCE(SUM(amount), 0)::BIGINT INTO reserved_amount
  FROM public.agent_withdrawals
  WHERE agent_user_id = auth.uid() AND status IN ('requested', 'processing');

  IF p_amount::BIGINT > available_balance - reserved_amount THEN
    RAISE EXCEPTION 'Withdrawal amount exceeds available commission balance';
  END IF;

  INSERT INTO public.agent_withdrawals (
    agent_user_id, amount, payment_method, payment_reference, status, client_request_id
  ) VALUES (
    auth.uid(), p_amount, p_payment_method,
    NULLIF(BTRIM(COALESCE(p_payment_reference, '')), ''), 'requested', p_client_request_id
  ) RETURNING id INTO withdrawal_id;

  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status, metadata
  ) VALUES (
    withdrawal_id, auth.uid(), 'requested', NULL, 'requested',
    jsonb_build_object('amount', p_amount, 'payment_method', p_payment_method)
  );
  RETURN withdrawal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_agent_withdrawal(INTEGER, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_agent_withdrawal(INTEGER, TEXT, TEXT, UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_agent_withdrawal(p_withdrawal_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_row public.agent_withdrawals%ROWTYPE;
  target_agent_user_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'You must be signed in'; END IF;
  SELECT agent_user_id INTO target_agent_user_id
  FROM public.agent_withdrawals WHERE id = p_withdrawal_id;
  IF NOT FOUND OR target_agent_user_id <> auth.uid() THEN
    RAISE EXCEPTION 'Withdrawal request not found';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::TEXT, 0));
  SELECT * INTO withdrawal_row FROM public.agent_withdrawals
  WHERE id = p_withdrawal_id AND agent_user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  IF withdrawal_row.status = 'cancelled' THEN RETURN TRUE; END IF;
  IF withdrawal_row.status <> 'requested' THEN
    RAISE EXCEPTION 'Only a withdrawal that has not entered processing can be cancelled';
  END IF;

  UPDATE public.agent_withdrawals SET status = 'cancelled', processed_at = NOW(), processed_by = auth.uid()
  WHERE id = withdrawal_row.id;
  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status
  ) VALUES (withdrawal_row.id, auth.uid(), 'cancelled', withdrawal_row.status, 'cancelled');
  RETURN TRUE;
END;
$$;
REVOKE ALL ON FUNCTION public.cancel_agent_withdrawal(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_agent_withdrawal(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_agent_withdrawal(
  p_withdrawal_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_row public.agent_withdrawals%ROWTYPE;
  target_agent_user_id UUID;
  available_balance BIGINT;
  reserved_amount BIGINT;
  normalized_note TEXT := NULLIF(BTRIM(COALESCE(p_note, '')), '');
BEGIN
  PERFORM public.require_platform_permission('finance.withdrawals.review');
  IF p_status NOT IN ('processing', 'rejected') THEN
    RAISE EXCEPTION 'Choose processing or rejected; payout confirmation is a separate operation';
  END IF;
  IF p_status = 'rejected' AND normalized_note IS NULL THEN
    RAISE EXCEPTION 'A rejection reason is required';
  END IF;

  SELECT agent_user_id INTO target_agent_user_id
  FROM public.agent_withdrawals WHERE id = p_withdrawal_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_agent_user_id::TEXT, 0));
  SELECT * INTO withdrawal_row FROM public.agent_withdrawals WHERE id = p_withdrawal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;

  IF p_status = 'rejected' AND EXISTS (
    SELECT 1 FROM public.agent_withdrawal_payout_attempts
    WHERE withdrawal_id = withdrawal_row.id AND outcome = 'started'
  ) THEN
    RAISE EXCEPTION 'Resolve the active payout attempt before rejecting this withdrawal';
  END IF;

  IF p_status = 'processing' AND withdrawal_row.status = 'processing' THEN RETURN TRUE; END IF;
  IF p_status = 'rejected' AND withdrawal_row.status = 'rejected' THEN RETURN TRUE; END IF;
  IF withdrawal_row.status NOT IN ('requested', 'processing') THEN
    RAISE EXCEPTION 'This withdrawal is no longer actionable';
  END IF;

  IF p_status = 'processing' THEN
    SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0))), 0)
    INTO available_balance
    FROM public.commissions c
    LEFT JOIN LATERAL (
      SELECT SUM(cl.amount)::BIGINT AS reversed_amount FROM public.commission_ledger cl
      WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
    ) r ON TRUE
    LEFT JOIN LATERAL (
      SELECT SUM(cl.amount)::BIGINT AS paid_amount FROM public.commission_ledger cl
      WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
    ) p ON TRUE
    WHERE c.agent_user_id = withdrawal_row.agent_user_id AND c.status = 'available';
    SELECT COALESCE(SUM(amount), 0)::BIGINT INTO reserved_amount
    FROM public.agent_withdrawals
    WHERE agent_user_id = withdrawal_row.agent_user_id AND status IN ('requested', 'processing');
    IF available_balance < reserved_amount THEN
      RAISE EXCEPTION 'Current net commission no longer covers all reserved withdrawals';
    END IF;
  END IF;

  UPDATE public.agent_withdrawals
  SET status = p_status,
      note = COALESCE(normalized_note, note),
      processed_at = CASE WHEN p_status = 'rejected' THEN NOW() ELSE processed_at END,
      processed_by = auth.uid()
  WHERE id = withdrawal_row.id;

  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status, metadata
  ) VALUES (
    withdrawal_row.id, auth.uid(), p_status, withdrawal_row.status, p_status,
    jsonb_build_object('note', normalized_note)
  );
  PERFORM public.record_platform_audit_event(
    'agent_withdrawal_' || p_status, 'agent_withdrawal', withdrawal_row.id::TEXT,
    NULL, NULL,
    jsonb_build_object('agent_user_id', withdrawal_row.agent_user_id,
      'amount', withdrawal_row.amount, 'previous_status', withdrawal_row.status,
      'new_status', p_status, 'note', normalized_note)
  );
  RETURN TRUE;
END;
$$;
REVOKE ALL ON FUNCTION public.review_agent_withdrawal(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_agent_withdrawal(UUID, TEXT, TEXT) TO authenticated;

-- Claim a single payout attempt before initiating any external transfer. This
-- closes the gap where two admins could both send money before either recorded
-- a post-transfer confirmation. A started attempt remains reserved until a
-- confirmed failure or success is recorded and reconciled.
CREATE OR REPLACE FUNCTION public.begin_agent_withdrawal_payout(
  p_withdrawal_id UUID,
  p_attempt_key UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_row public.agent_withdrawals%ROWTYPE;
  target_agent_user_id UUID;
  attempt_row public.agent_withdrawal_payout_attempts%ROWTYPE;
  attempt_id UUID;
  available_balance BIGINT;
  reserved_amount BIGINT;
BEGIN
  PERFORM public.require_platform_permission('finance.withdrawals.review');
  IF p_attempt_key IS NULL THEN RAISE EXCEPTION 'A payout attempt key is required'; END IF;
  SELECT agent_user_id INTO target_agent_user_id
  FROM public.agent_withdrawals WHERE id = p_withdrawal_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_agent_user_id::TEXT, 0));
  SELECT * INTO withdrawal_row FROM public.agent_withdrawals
  WHERE id = p_withdrawal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;

  SELECT * INTO attempt_row FROM public.agent_withdrawal_payout_attempts
  WHERE withdrawal_id = withdrawal_row.id AND attempt_key = p_attempt_key;
  IF FOUND THEN
    IF attempt_row.outcome = 'started' THEN RETURN attempt_row.id; END IF;
    RAISE EXCEPTION 'This attempt key has already been finalized; use a new key only after a recorded failure';
  END IF;
  IF withdrawal_row.status <> 'processing' THEN
    RAISE EXCEPTION 'Only a processing withdrawal can start a payout attempt';
  END IF;
  IF NULLIF(BTRIM(COALESCE(withdrawal_row.payment_reference, '')), '') IS NULL THEN
    RAISE EXCEPTION 'This withdrawal has no payout destination; reject it and submit a new request with destination details';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.agent_withdrawal_payout_attempts
    WHERE withdrawal_id = withdrawal_row.id AND outcome IN ('started', 'confirmed')
  ) THEN
    RAISE EXCEPTION 'This withdrawal already has an active or confirmed payout attempt';
  END IF;

  SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0))), 0)
  INTO available_balance
  FROM public.commissions c
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS reversed_amount FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
  ) r ON TRUE
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS paid_amount FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
  ) p ON TRUE
  WHERE c.agent_user_id = withdrawal_row.agent_user_id AND c.status = 'available';
  SELECT COALESCE(SUM(amount), 0)::BIGINT INTO reserved_amount
  FROM public.agent_withdrawals
  WHERE agent_user_id = withdrawal_row.agent_user_id AND status IN ('requested', 'processing');
  IF available_balance < reserved_amount THEN
    RAISE EXCEPTION 'Current net commission no longer covers all reserved withdrawals';
  END IF;

  INSERT INTO public.agent_withdrawal_payout_attempts (
    withdrawal_id, attempt_key, outcome, amount, actor_user_id
  ) VALUES (
    withdrawal_row.id, p_attempt_key, 'started', withdrawal_row.amount, auth.uid()
  ) RETURNING id INTO attempt_id;
  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status,
    payout_attempt_id, metadata
  ) VALUES (
    withdrawal_row.id, auth.uid(), 'payout_started', withdrawal_row.status, withdrawal_row.status,
    attempt_id, jsonb_build_object('amount', withdrawal_row.amount)
  );
  PERFORM public.record_platform_audit_event(
    'agent_withdrawal_payout_started', 'agent_withdrawal', withdrawal_row.id::TEXT,
    NULL, NULL,
    jsonb_build_object('attempt_id', attempt_id, 'amount', withdrawal_row.amount,
      'agent_user_id', withdrawal_row.agent_user_id)
  );
  RETURN attempt_id;
END;
$$;
REVOKE ALL ON FUNCTION public.begin_agent_withdrawal_payout(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.begin_agent_withdrawal_payout(UUID, UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.record_agent_withdrawal_payout_failure(
  p_withdrawal_id UUID,
  p_attempt_key UUID,
  p_failure_reason TEXT,
  p_provider_reference TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_row public.agent_withdrawals%ROWTYPE;
  target_agent_user_id UUID;
  attempt_row public.agent_withdrawal_payout_attempts%ROWTYPE;
  attempt_id UUID;
  normalized_reason TEXT := NULLIF(BTRIM(COALESCE(p_failure_reason, '')), '');
  normalized_reference TEXT := NULLIF(BTRIM(COALESCE(p_provider_reference, '')), '');
BEGIN
  PERFORM public.require_platform_permission('finance.withdrawals.review');
  IF p_attempt_key IS NULL OR normalized_reason IS NULL THEN
    RAISE EXCEPTION 'A retry key and failure reason are required';
  END IF;
  SELECT agent_user_id INTO target_agent_user_id
  FROM public.agent_withdrawals WHERE id = p_withdrawal_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(target_agent_user_id::TEXT, 0));
  SELECT * INTO withdrawal_row FROM public.agent_withdrawals WHERE id = p_withdrawal_id FOR UPDATE;
  IF NOT FOUND OR withdrawal_row.status <> 'processing' THEN
    RAISE EXCEPTION 'Only a processing withdrawal can record a failed payout attempt';
  END IF;

  SELECT * INTO attempt_row FROM public.agent_withdrawal_payout_attempts
  WHERE withdrawal_id = withdrawal_row.id AND attempt_key = p_attempt_key;
  IF FOUND THEN
    IF attempt_row.outcome = 'failed' AND attempt_row.failure_reason = normalized_reason
      AND attempt_row.payout_reference IS NOT DISTINCT FROM normalized_reference THEN
      RETURN attempt_row.id;
    END IF;
    IF attempt_row.outcome <> 'started' THEN
      RAISE EXCEPTION 'Payout attempt key was already finalized with different details';
    END IF;
    UPDATE public.agent_withdrawal_payout_attempts
    SET outcome = 'failed', payout_reference = normalized_reference,
        failure_reason = normalized_reason
    WHERE id = attempt_row.id;
    attempt_id := attempt_row.id;
  ELSE
    RAISE EXCEPTION 'Start the payout attempt before recording its result';
  END IF;
  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status,
    payout_attempt_id, metadata
  ) VALUES (
    withdrawal_row.id, auth.uid(), 'payout_failed', withdrawal_row.status, withdrawal_row.status,
    attempt_id, jsonb_build_object('provider_reference', normalized_reference,
      'failure_reason', normalized_reason, 'amount', withdrawal_row.amount)
  );
  PERFORM public.record_platform_audit_event(
    'agent_withdrawal_payout_failed', 'agent_withdrawal', withdrawal_row.id::TEXT,
    NULL, NULL,
    jsonb_build_object('attempt_id', attempt_id, 'amount', withdrawal_row.amount,
      'provider_reference', normalized_reference, 'failure_reason', normalized_reason)
  );
  RETURN attempt_id;
END;
$$;
REVOKE ALL ON FUNCTION public.record_agent_withdrawal_payout_failure(UUID, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_agent_withdrawal_payout_failure(UUID, UUID, TEXT, TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.confirm_agent_withdrawal_payout(
  p_withdrawal_id UUID,
  p_attempt_key UUID,
  p_payout_reference TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  withdrawal_row public.agent_withdrawals%ROWTYPE;
  target_agent_user_id UUID;
  attempt_row public.agent_withdrawal_payout_attempts%ROWTYPE;
  commission_row RECORD;
  attempt_id UUID;
  remaining_amount BIGINT;
  commission_available BIGINT;
  allocation_amount BIGINT;
  available_balance BIGINT;
  reserved_amount BIGINT;
  normalized_reference TEXT := NULLIF(BTRIM(COALESCE(p_payout_reference, '')), '');
BEGIN
  PERFORM public.require_platform_permission('finance.withdrawals.review');
  IF p_attempt_key IS NULL OR normalized_reference IS NULL THEN
    RAISE EXCEPTION 'A retry key and actual payout reference are required';
  END IF;
  SELECT agent_user_id INTO target_agent_user_id
  FROM public.agent_withdrawals WHERE id = p_withdrawal_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;
  -- This is the same per-agent advisory lock used by withdrawal requests and
  -- migration 095 refund reversals; either the payout or refund observes the other.
  PERFORM pg_advisory_xact_lock(hashtextextended(target_agent_user_id::TEXT, 0));
  SELECT * INTO withdrawal_row FROM public.agent_withdrawals WHERE id = p_withdrawal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal request not found'; END IF;

  SELECT * INTO attempt_row FROM public.agent_withdrawal_payout_attempts
  WHERE withdrawal_id = withdrawal_row.id AND outcome = 'confirmed';
  IF FOUND THEN
    IF attempt_row.attempt_key = p_attempt_key AND attempt_row.payout_reference = normalized_reference THEN
      RETURN attempt_row.id;
    END IF;
    RAISE EXCEPTION 'This withdrawal already has a confirmed payout';
  END IF;
  SELECT * INTO attempt_row FROM public.agent_withdrawal_payout_attempts
  WHERE withdrawal_id = withdrawal_row.id AND attempt_key = p_attempt_key;
  IF NOT FOUND OR attempt_row.outcome <> 'started' THEN
    RAISE EXCEPTION 'Start this payout attempt before confirming the external transfer';
  END IF;
  IF withdrawal_row.status <> 'processing' THEN
    RAISE EXCEPTION 'Only a processing withdrawal can be paid';
  END IF;

  SELECT COALESCE(SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0))), 0)
  INTO available_balance
  FROM public.commissions c
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS reversed_amount FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
  ) r ON TRUE
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount)::BIGINT AS paid_amount FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
  ) p ON TRUE
  WHERE c.agent_user_id = withdrawal_row.agent_user_id AND c.status = 'available';
  SELECT COALESCE(SUM(amount), 0)::BIGINT INTO reserved_amount
  FROM public.agent_withdrawals
  WHERE agent_user_id = withdrawal_row.agent_user_id AND status IN ('requested', 'processing');
  IF available_balance < reserved_amount THEN
    RAISE EXCEPTION 'Current net commission no longer covers all reserved withdrawals';
  END IF;

  attempt_id := attempt_row.id;

  remaining_amount := withdrawal_row.amount;
  FOR commission_row IN
    SELECT c.id,
      GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0))::BIGINT AS amount_available
    FROM public.commissions c
    LEFT JOIN LATERAL (
      SELECT SUM(cl.amount)::BIGINT AS reversed_amount FROM public.commission_ledger cl
      WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
    ) r ON TRUE
    LEFT JOIN LATERAL (
      SELECT SUM(cl.amount)::BIGINT AS paid_amount FROM public.commission_ledger cl
      WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
    ) p ON TRUE
    WHERE c.agent_user_id = withdrawal_row.agent_user_id AND c.status = 'available'
    ORDER BY c.available_at, c.created_at, c.id
    FOR UPDATE OF c
  LOOP
    EXIT WHEN remaining_amount = 0;
    commission_available := commission_row.amount_available;
    allocation_amount := LEAST(remaining_amount, commission_available);
    IF allocation_amount > 0 THEN
      INSERT INTO public.commission_ledger (
        agent_user_id, organizer_id, commission_id, withdrawal_id,
        payout_attempt_id, entry_type, amount, idempotency_key, actor_user_id
      ) VALUES (
        withdrawal_row.agent_user_id,
        (SELECT c.organizer_id FROM public.commissions c WHERE c.id = commission_row.id),
        commission_row.id, withdrawal_row.id, attempt_id, 'withdrawal',
        -allocation_amount::INTEGER,
        'agent-withdrawal:' || withdrawal_row.id::TEXT || ':' || commission_row.id::TEXT,
        auth.uid()
      );
      remaining_amount := remaining_amount - allocation_amount;
    END IF;
  END LOOP;
  IF remaining_amount <> 0 THEN
    RAISE EXCEPTION 'Commission allocation changed while confirming payout; no payout was recorded';
  END IF;

  UPDATE public.agent_withdrawal_payout_attempts
  SET outcome = 'confirmed', payout_reference = normalized_reference
  WHERE id = attempt_id;

  UPDATE public.agent_withdrawals
  SET status = 'paid', processed_at = NOW(), processed_by = auth.uid(),
      note = COALESCE(note, 'Payout confirmed: ' || normalized_reference)
  WHERE id = withdrawal_row.id;

  INSERT INTO public.agent_withdrawal_events (
    withdrawal_id, actor_user_id, action, previous_status, new_status,
    payout_attempt_id, metadata
  ) VALUES (
    withdrawal_row.id, auth.uid(), 'payout_confirmed', withdrawal_row.status, 'paid',
    attempt_id, jsonb_build_object('amount', withdrawal_row.amount,
      'payout_reference', normalized_reference)
  );
  PERFORM public.record_platform_audit_event(
    'agent_withdrawal_payout_confirmed', 'agent_withdrawal', withdrawal_row.id::TEXT,
    NULL, NULL,
    jsonb_build_object('attempt_id', attempt_id, 'amount', withdrawal_row.amount,
      'payout_reference', normalized_reference, 'agent_user_id', withdrawal_row.agent_user_id)
  );
  RETURN attempt_id;
END;
$$;
REVOKE ALL ON FUNCTION public.confirm_agent_withdrawal_payout(UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_agent_withdrawal_payout(UUID, UUID, TEXT) TO authenticated;

-- A reversal after a confirmed payout remains a separately visible recovery
-- balance, not an automatic deduction against another/future commission.
-- For each commission: outstanding recovery is max(0, -(original + reversal + payout ledger)).

DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.agent_withdrawals', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_withdrawals', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawals', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated direct writes to agent_withdrawals remain enabled';
  END IF;
  IF has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'INSERT')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.agent_withdrawal_payout_attempts', 'DELETE') THEN
    RAISE EXCEPTION 'Authenticated direct writes to payout attempts remain enabled';
  END IF;
END;
$$;
