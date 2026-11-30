-- QPassa Phase 10 read-only agent-withdrawal preflight and reconciliation.
-- All statements are SELECT-only. No migration, backfill, repair, or data write.
-- Run Section A before migration 096. Run Section B only after an approved
-- staging migration 096. This file has NOT been executed against a database.

-- A1. Complete historical withdrawal inventory. payment_reference is the
-- recipient destination in the legacy schema, not a transfer receipt.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount AS expected_amount,
       w.payment_method, w.payment_reference AS destination_reference,
       w.status, w.requested_at, w.processed_at
FROM public.agent_withdrawals w
ORDER BY w.requested_at, w.id;

-- A2. Historical paid withdrawals: expected amount vs total and attributable
-- commission-ledger debit. A debit is attributable only when both the ledger
-- agent and referenced commission belong to the withdrawing agent.
SELECT w.id AS withdrawal_id, w.agent_user_id,
       w.amount AS expected_payout_amount,
       -COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
       ), 0) AS total_negative_ledger_debit,
       -COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ), 0) AS attributable_commission_debit,
       COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount > 0
       ), 0) AS unexpected_positive_withdrawal_entries,
       COUNT(cl.id) FILTER (WHERE cl.entry_type = 'withdrawal') AS withdrawal_ledger_rows,
       COUNT(cl.id) FILTER (
         WHERE cl.entry_type = 'withdrawal'
           AND (cl.commission_id IS NULL OR c.id IS NULL
             OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id
             OR c.agent_user_id IS DISTINCT FROM w.agent_user_id)
       ) AS unattributed_or_mismatched_rows,
       (w.amount - -COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ), 0)) AS expected_minus_attributable_debit,
       NULL::TEXT AS confirmed_transfer_reference,
       w.payment_reference AS destination_only_not_transfer_proof
FROM public.agent_withdrawals w
LEFT JOIN public.commission_ledger cl ON cl.withdrawal_id = w.id
LEFT JOIN public.commissions c ON c.id = cl.commission_id
WHERE w.status = 'paid'
GROUP BY w.id, w.agent_user_id, w.amount, w.payment_method,
         w.payment_reference, w.status, w.requested_at, w.processed_at
ORDER BY w.processed_at, w.id;

-- A3. Historical paid withdrawals with no commission-attributed payout debit.
-- These are reconciliation blockers; do not insert balancing ledger rows.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount AS expected_amount,
       COALESCE(SUM(-cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ), 0) AS attributable_debit,
       COUNT(cl.id) FILTER (
         WHERE cl.entry_type = 'withdrawal'
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ) AS attributable_rows
FROM public.agent_withdrawals w
LEFT JOIN public.commission_ledger cl ON cl.withdrawal_id = w.id
LEFT JOIN public.commissions c ON c.id = cl.commission_id
WHERE w.status = 'paid'
GROUP BY w.id, w.agent_user_id, w.amount
HAVING COUNT(cl.id) FILTER (
         WHERE cl.entry_type = 'withdrawal'
           AND cl.amount < 0
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ) = 0
    OR COALESCE(SUM(-cl.amount) FILTER (
         WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
           AND cl.agent_user_id = w.agent_user_id
           AND c.agent_user_id = w.agent_user_id
       ), 0) <> w.amount
ORDER BY w.id;

-- A4. Paid withdrawals whose ledger rows do not resolve to a commission owned
-- by the same agent, and paid withdrawals without any commission record.
SELECT DISTINCT w.id AS withdrawal_id, w.agent_user_id, w.amount,
       cl.id AS ledger_id, cl.agent_user_id AS ledger_agent_user_id,
       cl.commission_id, c.agent_user_id AS commission_agent_user_id,
       CASE WHEN cl.id IS NULL THEN 'no ledger row'
            WHEN cl.commission_id IS NULL THEN 'ledger row has no commission'
            WHEN c.id IS NULL THEN 'commission row missing'
            WHEN cl.agent_user_id IS DISTINCT FROM w.agent_user_id THEN 'ledger agent mismatch'
            WHEN c.agent_user_id IS DISTINCT FROM w.agent_user_id THEN 'commission agent mismatch'
            ELSE 'review' END AS discrepancy
FROM public.agent_withdrawals w
LEFT JOIN public.commission_ledger cl
  ON cl.withdrawal_id = w.id AND cl.entry_type = 'withdrawal'
LEFT JOIN public.commissions c ON c.id = cl.commission_id
WHERE w.status = 'paid'
  AND (cl.id IS NULL OR cl.commission_id IS NULL OR c.id IS NULL
    OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id
    OR c.agent_user_id IS DISTINCT FROM w.agent_user_id)
ORDER BY w.id, cl.id;

-- A5. Historical active requests and reservations that remain in flight.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount,
       w.payment_method, w.payment_reference AS destination_reference,
       w.status, w.requested_at, w.processed_at
FROM public.agent_withdrawals w
WHERE w.status IN ('requested', 'processing')
ORDER BY w.status, w.requested_at, w.id;

-- A6. Rejected withdrawals with any withdrawal-type commission-ledger debit.
-- Such a debit requires manual reconciliation; the query does not reverse it.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount, w.status,
       cl.id AS ledger_id, cl.amount AS ledger_amount, cl.commission_id, cl.created_at
FROM public.agent_withdrawals w
JOIN public.commission_ledger cl
  ON cl.withdrawal_id = w.id AND cl.entry_type = 'withdrawal'
WHERE w.status = 'rejected'
ORDER BY w.id, cl.created_at, cl.id;

-- A7. Duplicate legacy payment_reference values are duplicate destinations,
-- not proof of duplicate external transfers. The legacy schema has no separate
-- transfer-reference column to query.
SELECT w.payment_method, BTRIM(w.payment_reference) AS repeated_destination,
       COUNT(*) AS withdrawal_count,
       ARRAY_AGG(w.id ORDER BY w.requested_at) AS withdrawal_ids
FROM public.agent_withdrawals w
WHERE NULLIF(BTRIM(w.payment_reference), '') IS NOT NULL
GROUP BY w.payment_method, BTRIM(w.payment_reference)
HAVING COUNT(*) > 1
ORDER BY withdrawal_count DESC, w.payment_method, repeated_destination;

-- A8. Malformed/unlinked legacy withdrawal ledger entries, irrespective of
-- parent status. All rows are reported without modification.
SELECT cl.id AS ledger_id, cl.withdrawal_id, cl.agent_user_id,
       cl.commission_id, cl.amount, w.status AS withdrawal_status,
       w.agent_user_id AS withdrawal_agent_user_id,
       c.agent_user_id AS commission_agent_user_id
FROM public.commission_ledger cl
LEFT JOIN public.agent_withdrawals w ON w.id = cl.withdrawal_id
LEFT JOIN public.commissions c ON c.id = cl.commission_id
WHERE cl.entry_type = 'withdrawal'
  AND (cl.withdrawal_id IS NULL OR cl.commission_id IS NULL OR cl.amount >= 0
    OR w.id IS NULL OR w.status <> 'paid' OR c.id IS NULL
    OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id
    OR c.agent_user_id IS DISTINCT FROM w.agent_user_id)
ORDER BY cl.created_at, cl.id;

-- A9. Commission residuals after reversals and any historical withdrawal debits.
-- Negative residuals are recovery-review balances; this query does not net them
-- against another commission or initiate repayment.
SELECT c.agent_user_id, c.organizer_id, c.id AS commission_id,
       c.amount AS original_commission_amount,
       COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'reversal'), 0) AS reversal_total,
       COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'withdrawal'), 0) AS payout_debit_total,
       c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0) AS commission_residual,
       GREATEST(0, -(c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0))) AS recovery_review_amount
FROM public.commissions c
LEFT JOIN public.commission_ledger cl ON cl.commission_id = c.id
GROUP BY c.agent_user_id, c.organizer_id, c.id, c.amount
HAVING c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0) < 0
ORDER BY c.agent_user_id, c.id;

-- A10. Paid or processing withdrawals with no identifiable payout destination.
-- payment_reference is a recipient destination, never payout evidence.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount, w.status,
       w.payment_method, w.requested_at, w.processed_at,
       'Historical destination missing or whitespace-only' AS exception
FROM public.agent_withdrawals w
WHERE w.status IN ('paid', 'processing')
  AND NULLIF(BTRIM(COALESCE(w.payment_reference, '')), '') IS NULL
ORDER BY w.status, w.requested_at, w.id;

-- Section B — run only after migration 096 has been separately applied and
-- reviewed in staging. These remain read-only invariant/reconciliation queries.

-- B1. Every paid withdrawal must have exactly one confirmed attempt linked to
-- it, exactly one normalized nonblank confirmed reference, the attempt amount
-- equal to the withdrawal amount, and all ledger debits exactly match it.
WITH attempt_summary AS (
  SELECT a.withdrawal_id,
         COUNT(*) FILTER (WHERE a.outcome = 'confirmed') AS confirmed_attempt_count,
         COUNT(*) FILTER (
           WHERE a.outcome = 'confirmed'
             AND NULLIF(BTRIM(COALESCE(a.payout_reference, '')), '') IS NOT NULL
         ) AS nonblank_confirmed_count,
         COUNT(DISTINCT NULLIF(BTRIM(a.payout_reference), '')) FILTER (
           WHERE a.outcome = 'confirmed'
         ) AS distinct_normalized_confirmed_references,
         COUNT(*) FILTER (
           WHERE a.outcome = 'confirmed'
             AND (a.amount IS DISTINCT FROM w.amount)
         ) AS confirmed_amount_mismatches
  FROM public.agent_withdrawal_payout_attempts a
  JOIN public.agent_withdrawals w ON w.id = a.withdrawal_id
  GROUP BY a.withdrawal_id, w.amount
), ledger_summary AS (
  SELECT cl.withdrawal_id,
         -COALESCE(SUM(cl.amount) FILTER (
           WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
         ), 0) AS total_negative_ledger_debit,
         -COALESCE(SUM(cl.amount) FILTER (
           WHERE cl.entry_type = 'withdrawal' AND cl.amount < 0
             AND cl.agent_user_id = w.agent_user_id
             AND c.agent_user_id = w.agent_user_id
         ), 0) AS attributable_ledger_debit,
         COUNT(*) FILTER (
           WHERE cl.entry_type = 'withdrawal' AND cl.amount >= 0
         ) AS positive_or_zero_withdrawal_rows,
         COUNT(*) FILTER (
           WHERE cl.entry_type = 'withdrawal'
             AND (cl.commission_id IS NULL OR cl.payout_attempt_id IS NULL
               OR a.id IS NULL OR a.outcome IS DISTINCT FROM 'confirmed'
               OR a.withdrawal_id IS DISTINCT FROM cl.withdrawal_id
               OR cl.agent_user_id IS DISTINCT FROM w.agent_user_id
               OR c.agent_user_id IS DISTINCT FROM w.agent_user_id)
         ) AS inconsistent_withdrawal_rows
  FROM public.commission_ledger cl
  JOIN public.agent_withdrawals w ON w.id = cl.withdrawal_id
  LEFT JOIN public.commissions c ON c.id = cl.commission_id
  LEFT JOIN public.agent_withdrawal_payout_attempts a ON a.id = cl.payout_attempt_id
  GROUP BY cl.withdrawal_id, w.agent_user_id
)
SELECT w.id AS withdrawal_id, w.agent_user_id,
       w.amount AS expected_amount,
       COALESCE(a.confirmed_attempt_count, 0) AS confirmed_attempt_count,
       COALESCE(a.nonblank_confirmed_count, 0) AS nonblank_confirmed_count,
       COALESCE(a.distinct_normalized_confirmed_references, 0)
         AS distinct_normalized_confirmed_references,
       COALESCE(a.confirmed_amount_mismatches, 0) AS confirmed_amount_mismatches,
       COALESCE(l.total_negative_ledger_debit, 0) AS total_ledger_debit,
       COALESCE(l.attributable_ledger_debit, 0) AS attributable_ledger_debit,
       COALESCE(l.positive_or_zero_withdrawal_rows, 0)
         AS positive_or_zero_withdrawal_rows,
       COALESCE(l.inconsistent_withdrawal_rows, 0) AS inconsistent_withdrawal_rows
FROM public.agent_withdrawals w
LEFT JOIN attempt_summary a ON a.withdrawal_id = w.id
LEFT JOIN ledger_summary l ON l.withdrawal_id = w.id
WHERE w.status = 'paid'
  AND (COALESCE(a.confirmed_attempt_count, 0) <> 1
    OR COALESCE(a.nonblank_confirmed_count, 0) <> 1
    OR COALESCE(a.distinct_normalized_confirmed_references, 0) <> 1
    OR COALESCE(a.confirmed_amount_mismatches, 0) <> 0
    OR COALESCE(l.total_negative_ledger_debit, 0) <> w.amount
    OR COALESCE(l.attributable_ledger_debit, 0) <> w.amount
    OR COALESCE(l.positive_or_zero_withdrawal_rows, 0) <> 0
    OR COALESCE(l.inconsistent_withdrawal_rows, 0) <> 0)
ORDER BY w.id;

-- B2. Duplicate confirmed payout references. Migration 096 has no provider
-- column and uses one global partial unique index on confirmed payout_reference.
-- This therefore assumes provider-global uniqueness. A provider-scoped or
-- case-insensitive semantics decision must be approved before changing it.
SELECT NULLIF(BTRIM(payout_reference), '') AS normalized_confirmed_reference,
       COUNT(*) AS reference_count,
       ARRAY_AGG(withdrawal_id ORDER BY created_at, id) AS withdrawal_ids
FROM public.agent_withdrawal_payout_attempts
WHERE outcome = 'confirmed'
  AND NULLIF(BTRIM(payout_reference), '') IS NOT NULL
GROUP BY NULLIF(BTRIM(payout_reference), '')
HAVING COUNT(*) > 1
ORDER BY normalized_confirmed_reference;

-- Also return blank confirmed references, if any; the check constraint should
-- prevent these, but direct/import drift must be investigated.
SELECT id AS payout_attempt_id, withdrawal_id, payout_reference
FROM public.agent_withdrawal_payout_attempts
WHERE outcome = 'confirmed'
  AND NULLIF(BTRIM(COALESCE(payout_reference, '')), '') IS NULL
ORDER BY withdrawal_id, id;

-- B3. Failed attempts must have no withdrawal ledger debit. Legitimate later
-- retries are separate rows with a new attempt_key and remain started/failed.
SELECT a.id AS failed_attempt_id, a.withdrawal_id, a.attempt_key,
       a.amount, a.actor_user_id, a.failure_reason,
       COUNT(cl.id) AS linked_withdrawal_debits,
       COALESCE(SUM(cl.amount), 0) AS linked_signed_debit_total
FROM public.agent_withdrawal_payout_attempts a
LEFT JOIN public.commission_ledger cl
  ON cl.payout_attempt_id = a.id AND cl.entry_type = 'withdrawal'
WHERE a.outcome = 'failed'
GROUP BY a.id, a.withdrawal_id, a.attempt_key, a.amount,
         a.actor_user_id, a.failure_reason
HAVING COUNT(cl.id) > 0 OR COALESCE(SUM(cl.amount), 0) <> 0
ORDER BY a.withdrawal_id, a.id;

-- B4. Rejected/cancelled withdrawals must have no payout debit and no active
-- reservation. Status itself is the reservation invariant for this schema.
SELECT w.id AS withdrawal_id, w.agent_user_id, w.amount, w.status,
       COUNT(cl.id) FILTER (WHERE cl.entry_type = 'withdrawal') AS withdrawal_ledger_row_count,
       COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'withdrawal'), 0)
         AS signed_payout_debit
FROM public.agent_withdrawals w
LEFT JOIN public.commission_ledger cl ON cl.withdrawal_id = w.id
WHERE w.status IN ('rejected', 'cancelled')
GROUP BY w.id, w.agent_user_id, w.amount, w.status
HAVING COUNT(cl.id) FILTER (WHERE cl.entry_type = 'withdrawal') > 0
  OR COALESCE(SUM(cl.amount) FILTER (WHERE cl.entry_type = 'withdrawal'), 0) <> 0
ORDER BY w.id;

-- B5. Active reservations versus currently allocable commission balances.
WITH commission_balances AS (
  SELECT c.agent_user_id, c.id AS commission_id,
         GREATEST(0, c.amount + COALESCE(SUM(cl.amount) FILTER (
           WHERE cl.entry_type IN ('reversal', 'withdrawal')
         ), 0)) AS allocable_amount
  FROM public.commissions c
  LEFT JOIN public.commission_ledger cl ON cl.commission_id = c.id
  WHERE c.status = 'available'
  GROUP BY c.agent_user_id, c.id, c.amount
), balances_by_agent AS (
  SELECT agent_user_id, SUM(allocable_amount) AS allocable_amount
  FROM commission_balances GROUP BY agent_user_id
), reservations AS (
  SELECT agent_user_id, SUM(amount)::BIGINT AS reserved_amount
  FROM public.agent_withdrawals
  WHERE status IN ('requested', 'processing')
  GROUP BY agent_user_id
)
SELECT r.agent_user_id, r.reserved_amount,
       COALESCE(b.allocable_amount, 0) AS allocable_amount,
       r.reserved_amount - COALESCE(b.allocable_amount, 0) AS under_backed_amount
FROM reservations r
LEFT JOIN balances_by_agent b USING (agent_user_id)
WHERE r.reserved_amount > COALESCE(b.allocable_amount, 0)
ORDER BY r.agent_user_id;

-- B6. Negative commission residual/recovery report. Informational only: do not
-- net a residual against another commission or change future commission.
SELECT c.agent_user_id, c.organizer_id, c.id AS commission_id,
       c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0) AS commission_residual,
       GREATEST(0, -(c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0))) AS recovery_review_amount
FROM public.commissions c
LEFT JOIN public.commission_ledger cl ON cl.commission_id = c.id
GROUP BY c.agent_user_id, c.organizer_id, c.id, c.amount
HAVING c.amount + COALESCE(SUM(cl.amount) FILTER (
         WHERE cl.entry_type IN ('reversal', 'withdrawal')
       ), 0) < 0
ORDER BY c.agent_user_id, c.id;

-- B7. Any started attempt must belong to a processing withdrawal, match amount,
-- and have an actor. Orphaned or zero/multiple started attempts require manual
-- investigation; LEFT JOIN prevents orphan rows from being hidden.
WITH started_summary AS (
  SELECT withdrawal_id, COUNT(*) AS started_count
  FROM public.agent_withdrawal_payout_attempts
  WHERE outcome = 'started'
  GROUP BY withdrawal_id
)
SELECT a.id AS payout_attempt_id, a.withdrawal_id, a.attempt_key,
       a.amount AS attempt_amount, a.actor_user_id,
       w.status AS withdrawal_status, w.amount AS withdrawal_amount,
       w.agent_user_id,
       COALESCE(s.started_count, 0) AS started_attempt_count,
       CASE
         WHEN w.id IS NULL THEN 'missing withdrawal record'
         WHEN w.status IS DISTINCT FROM 'processing' THEN 'withdrawal not processing'
         WHEN a.amount IS DISTINCT FROM w.amount THEN 'attempt amount mismatch'
         WHEN a.actor_user_id IS NULL THEN 'missing actor'
         WHEN COALESCE(s.started_count, 0) > 1 THEN 'multiple started attempts'
         ELSE 'review'
       END AS discrepancy
FROM public.agent_withdrawal_payout_attempts a
LEFT JOIN public.agent_withdrawals w ON w.id = a.withdrawal_id
LEFT JOIN started_summary s ON s.withdrawal_id = a.withdrawal_id
WHERE a.outcome = 'started'
  AND (w.id IS NULL OR w.status IS DISTINCT FROM 'processing'
    OR a.amount IS DISTINCT FROM w.amount
    OR a.actor_user_id IS NULL
    OR COALESCE(s.started_count, 0) <> 1)
ORDER BY a.created_at, a.id;
