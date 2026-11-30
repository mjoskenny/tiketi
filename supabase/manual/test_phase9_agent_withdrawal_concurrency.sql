-- QPassa Phase 9 two-session concurrency test worksheet.
-- Prepared only; this file is NOT executed automatically and has NOT been run.
-- Requires a disposable staging database, valid JWT-authenticated test sessions,
-- and a commission/refund fixture described in phase9_agent_withdrawal_behavior.md.
-- Do not run these scenarios against production.

-- Run in BOTH independent authenticated sessions at the same time for duplicate
-- request idempotency. Configure each session with the same agent UUID and use
-- the same request UUID and identical payload. Replace the UUID literals.
--
-- BEGIN;
-- SET LOCAL ROLE authenticated;
-- SELECT set_config('request.jwt.claim.sub', '<agent-uuid>', TRUE);
-- SELECT public.request_agent_withdrawal(
--   1000, 'mobile_money', '<destination>', '<same-client-request-uuid>'
-- );
-- COMMIT;
--
-- After both sessions finish, expected: one agent_withdrawals row and both calls
-- returned the same withdrawal UUID.

-- Run in BOTH independent authenticated sessions at the same time for competing
-- reservations. Use distinct client request UUIDs and amounts that individually
-- fit but whose sum exceeds the fixture's current available commission balance.
-- One call must fail and the other must commit; a losing request leaves no row.
--
-- Session A:
-- BEGIN;
-- SET LOCAL ROLE authenticated;
-- SELECT set_config('request.jwt.claim.sub', '<agent-uuid>', TRUE);
-- SELECT public.request_agent_withdrawal(
--   <amount-a>, 'bank', '<destination-a>', '<request-uuid-a>'
-- );
-- COMMIT;
--
-- Session B (start concurrently with Session A):
-- BEGIN;
-- SET LOCAL ROLE authenticated;
-- SELECT set_config('request.jwt.claim.sub', '<agent-uuid>', TRUE);
-- SELECT public.request_agent_withdrawal(
--   <amount-b>, 'bank', '<destination-b>', '<request-uuid-b>'
-- );
-- COMMIT;

-- Postcondition: substitute the test agent UUID. This must return zero rows.
SELECT w.agent_user_id, SUM(w.amount) AS active_reserved,
       COALESCE((
         SELECT SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0)))
         FROM public.commissions c
         LEFT JOIN LATERAL (
           SELECT SUM(cl.amount) AS reversed_amount
           FROM public.commission_ledger cl
           WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
         ) r ON TRUE
         LEFT JOIN LATERAL (
           SELECT SUM(cl.amount) AS paid_amount
           FROM public.commission_ledger cl
           WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
         ) p ON TRUE
         WHERE c.agent_user_id = w.agent_user_id AND c.status = 'available'
       ), 0) AS available_net
FROM public.agent_withdrawals w
WHERE w.agent_user_id = '<agent-uuid>'
  AND w.status IN ('requested', 'processing')
GROUP BY w.agent_user_id
HAVING SUM(w.amount) > COALESCE((
  SELECT SUM(GREATEST(0, c.amount + COALESCE(r.reversed_amount, 0) + COALESCE(p.paid_amount, 0)))
  FROM public.commissions c
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount) AS reversed_amount
    FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'reversal' AND cl.amount < 0
  ) r ON TRUE
  LEFT JOIN LATERAL (
    SELECT SUM(cl.amount) AS paid_amount
    FROM public.commission_ledger cl
    WHERE cl.commission_id = c.id AND cl.entry_type = 'withdrawal' AND cl.amount < 0
  ) p ON TRUE
  WHERE c.agent_user_id = w.agent_user_id AND c.status = 'available'
), 0);
