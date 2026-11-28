# QPassa Phase 10 — Agent Withdrawal Migration Preflight and Historical Reconciliation

**Review date:** 2026-11-22  
**Scope:** Complete source review of proposed migration 096, compatibility with migrations 032/043/088–095, read-only historical reconciliation queries, two-session security/concurrency review, and proposed operational payout policy.  
**Database status:** **Not performed.** No database session was used. No migration or data change was executed.  
**Evidence status:** Source findings are repository-verified; historical balances, grants, RLS state, and migration history require the read-only staging preflight and have not been verified against a database.

## Executive result

Migration 096 is **not ready to apply until the pre-migration report has been reviewed**. The principal historical blocker is that the old schema has no separate confirmed-transfer reference or payout-attempt table. The original migration preflight rejected paid withdrawals only when their commission-ledger rows were missing or mismatched; it could therefore allow a historical `paid` row with a debit but without any evidence of an actual transfer. That contradicted the proposed invariant that every paid withdrawal has a successful attempt and receipt. Static review also identified that the original admin flow claimed success only after sending the external transfer, so two operators could initiate two payouts before either confirmation. The migration and admin workflow now add a pre-transfer attempt claim to close that race.

The migration preflight has been tightened: **any pre-existing `paid` or `processing` agent withdrawal now stops migration 096**. A legacy processing row could represent a transfer already sent but not recorded; no payout attempt, transfer receipt, or ledger adjustment is synthesized. The read-only Phase 10 SQL reports expected payout versus attributable debit and identifies other discrepancies; finance must reconcile them from external statements before any separately reviewed remediation. This migration has not been applied or executed, so SQL runtime validity and all live state remain unverified.

## 1. Migration 096 compatibility review

### Dependencies and replacement behavior

Migration 096 depends on the existing `agent_withdrawals`, `commissions`, `commission_ledger`, `profiles`, `platform_permissions`, and audit infrastructure:

- Migration 032 defines the agent withdrawal, commission, ledger tables, the commission-ledger withdrawal FK, and the original agent-only read/insert policies.
- Migration 043 defines the first `request_agent_withdrawal(INTEGER, TEXT, TEXT)` RPC and per-agent advisory lock. Migration 095 replaces that body to account for refund reversals.
- Migration 089 defines `has_platform_permission`, `record_platform_audit_event`, and the `finance.withdrawals.view` / `finance.withdrawals.review` permission keys.
- Migration 090 defines `require_platform_permission` and uses `finance.withdrawals.review` for organizer withdrawal review.
- Migrations 091–092 finalize the platform-admin model and governance/RLS helpers.
- Migration 093 adds commission-ledger idempotency keys and the commission sale/refund lifecycle.
- Migration 094 is in the reviewed deployment chain; 095 depends on the agent manual-sale/payment objects and replaces the final refund-aware commission and request-withdrawal implementations.

Migration 096 does not replace the 095 refund trigger or commission reversal trigger. It drops the old three-argument request RPC and creates a four-argument version requiring `p_client_request_id`; it adds separate agent withdrawal transition, payout-start, payout-failure, and payout-confirmation RPCs. A started attempt is claimed before any external transfer; its identity is fixed, it can transition once to failed or confirmed, and every transition is recorded in append-only events/audit. No migration 088–095 source function already provides agent payout processing or confirmation.

**Compatibility impact:** the old three-argument request RPC is intentionally removed. The deployed frontend and migration must be released in a coordinated window: disable the withdrawal request UI, apply 096 in staging/approved sequence, deploy the frontend that sends `p_client_request_id`, then re-enable requests. Old clients calling the three-argument RPC will fail after the database change; the new client calling the four-argument RPC fails before it exists. Do not leave an old/new client mismatch during rollout.

### Static SQL and PL/pgSQL findings

Source review confirmed these expected patterns:

- New `SECURITY DEFINER` RPCs use fixed `search_path = public, pg_temp`.
- Admin processing/rejection/failure/confirmation call `require_platform_permission('finance.withdrawals.review')`.
- The agent request and payout/refund routines use the same per-agent `pg_advisory_xact_lock(hashtextextended(agent_user_id::TEXT, 0))` convention as migration 095; payout/review/cancel also lock the withdrawal row before transition.
- The migration revokes client table writes and grants scoped reads. Agent read policies are own-row only; admin read policies require `finance.withdrawals.view`; no organizer read policy is introduced.
- Request idempotency is per agent/client UUID; attempt idempotency is per withdrawal/attempt UUID; one active `started` attempt and one confirmed attempt per withdrawal are constrained; one unique nonblank confirmed reference is enforced; payout ledger allocations are linked to attempt and withdrawal.
- New withdrawal requests require a destination, and payout claims refuse legacy processing requests with no recorded destination. This closes a source gap where bank requests could be created with a null destination. Any legacy active request without a destination needs rejection/re-submission, not inferred details.
- Processing/rejection is separate from success confirmation. An administrator must claim the attempt before sending funds. A confirmed transfer transitions the claimed attempt to `confirmed`, allocates per-commission negative ledger entries, sets `paid`, and writes event/admin audit records in one transaction. A confirmed failure transitions the same attempt to `failed` without a debit and keeps the request reserved.
- A `BEFORE UPDATE` refund guard takes the same per-agent advisory lock as the 095 refund logic and payout claim. If a payout attempt is already `started`, processed refund transitions fail until the external attempt is resolved. If refund processing wins the lock first, the subsequent payout claim checks the reduced balance.

No PostgreSQL parser, migration runner, staging database, or live function catalog was available. Therefore this is a **static source review**, not an executed SQL syntax check. The SQL files still require application to a disposable database before staging approval. `CREATE TABLE IF NOT EXISTS` also cannot validate a pre-existing, manually created object with the same name; catalog checks must verify resulting columns, constraints, and indexes.

### Historical preflight correction and remaining limitations

- **Corrected:** the migration now aborts on every historical `paid` withdrawal. The legacy schema cannot establish a Phase 10 confirmed attempt/reference and this migration must not fabricate one.
- **Corrected:** the migration also stops on any legacy `processing` withdrawal until its external outcome is known, preventing an unrecorded payout from being repeated.
- **Corrected:** existing withdrawal-ledger rows are rejected if they are nonnegative, unattributed, linked to a non-paid withdrawal, or have an agent/commission ownership mismatch. No ledger row is repaired or inserted.
- **Corrected:** new requests require a receiving destination. A legacy processing request with a missing destination cannot be claimed for payout.
- **Still manual:** a source query cannot prove that a transfer occurred. Legacy `payment_reference` is the receiving destination, not a transfer receipt.
- **Still manual:** a negative commission residual can be a valid post-payout refund recovery candidate. It is reported per commission and is not netted against another commission.
- **Still to verify:** actual migration ordering/history, effective grants, RLS policies, PostgREST relationship metadata, and current staging data.

## 2. Read-only historical reconciliation

Run Section A of [test_phase10_agent_withdrawal_preflight.sql](supabase/manual/test_phase10_agent_withdrawal_preflight.sql) **before** migration 096, against a read-only staging role where possible. It is a SELECT-only report and does not create missing debits or modify statuses. It returns:

- all historical agent withdrawals and their status/destination;
- each paid withdrawal's expected amount, total negative ledger debit, commission-attributable debit, positive/unattributed rows, and difference;
- paid withdrawals with zero/partial/excess attributable debits or no commission attribution;
- requested and processing reservations;
- rejected withdrawals with payout debits;
- repeated legacy destination references (not actual transfer references);
- malformed/unlinked withdrawal ledger rows; and
- per-commission residuals after reversals and ledgered payouts.

The old schema does not store a separate actual payout reference. The report therefore labels the historical confirmed transfer reference as unavailable and does not treat `payment_reference` as proof. Any paid row is a migration blocker until finance compares its amount, linked commission allocations, and provider statement, then signs off on a separately reviewed remediation plan. Do not insert synthetic ledger entries or attempt records to make the migration pass.

Section B of the same script is only for after migration 096 has been separately applied in staging. It lists paid rows missing exactly one successful attempt, amount-mismatched or unattributable debits, duplicate confirmed references, failed attempts with debits, rejected/cancelled withdrawals with debits, under-backed reservations, and post-payout recovery-review residuals.

### Manual reconciliation report template

Finance should record one line per historical paid withdrawal with:

| Field | Source/evidence |
|---|---|
| Withdrawal UUID / agent / requested amount / method / destination | Legacy database row |
| Total withdrawal-type ledger debit | Read-only query result |
| Commission-attributable debit and source commission IDs | Read-only query result plus commission ownership check |
| Difference (`expected amount - attributable debit`) | Computed; must be zero or explicitly explained |
| Actual provider transfer reference and settled result | Provider portal/bank/Mobile Money statement; not legacy `payment_reference` |
| Discrepancy classification and proposed treatment | Finance reviewer; no automatic correction |
| Evidence reviewer / approval date | Authorized finance sign-off |
| Migration disposition | Block / separately reviewed remediation / no historical paid rows |

## 3. Financial invariant review

| Invariant | Source/migration mechanism | Preflight assertion |
|---|---|---|
| One successful attempt per paid withdrawal | Unique partial index plus confirmation RPC and single transaction | Section B1 expects exactly one for every paid row. |
| Unique confirmed transfer reference | Unique partial index on confirmed payout references | Section B2 should return no rows. |
| Paid payout debit equals payout amount | Negative commission-ledger allocations tied to withdrawal and attempt | Sections B1/B3 compare total and attributable debit with requested amount. |
| Allocation does not exceed net available commission at confirmation | Per-agent advisory lock, current net calculation, reservation check, ordered per-commission allocation | Runtime behavior requires staging tests; negative current residuals are separately reported because a later refund may legitimately create recovery. |
| Failed attempts do not debit commissions | Failure RPC writes attempt/event/audit only | Section B3 should return no rows. |
| Rejected/cancelled requests do not reserve or debit | Reservation query includes only `requested`/`processing`; rejection/cancel add terminal status | Section B4 finds any terminal withdrawal debit; reservation is excluded by status. |
| Post-payout reversals remain visible | Original amount plus reversal and payout-ledger rows yield a per-commission residual | Sections A9/B6 report negative residuals; no future earnings are automatically deducted. |
| Historical commission/payout records remain unchanged | Migration adds metadata/tables and does not update commission or historical withdrawal rows | Compare pre/post exports of original commission IDs, amount/rate/status, withdrawal IDs, amount/status/reference/timestamps; migration must stop for legacy paid data. |

An under-backed request/processing reservation can occur if a refund reversal lands after request. The design intentionally does not auto-cancel or release it. Processing/confirmation should fail until an authorized administrator rejects it or the remaining net balance covers all active reservations.

## 4. Two-session concurrency and authorization review

Migration 095 refund processing and Phase 9 withdrawal request/processing/payout paths all use the same per-agent advisory-lock key expression. For a refund-versus-payout-claim race, a refund that obtains the lock first commits and the subsequent claim rechecks the reduced balance; a claim that commits first leaves a `started` attempt that makes the refund trigger reject processing until the provider outcome is resolved. This is source-level compatibility, not evidence that the actual database has the expected final migration definitions or enabled triggers.

The Phase 9 staging matrix was expanded in [phase9_agent_withdrawal_behavior.md](supabase/manual/phase9_agent_withdrawal_behavior.md) to explicitly require:

1. Two simultaneous withdrawal requests with different idempotency keys whose total exceeds available commission.
2. Two simultaneous same-key withdrawal retries returning one ID.
3. Two simultaneous payout-attempt claims for one processing withdrawal using distinct keys: exactly one claim succeeds, and the losing operator does not initiate a transfer.
4. Two simultaneous confirmations for the same withdrawal/key/reference returning one successful attempt and one debit set; a different key/reference after success must fail.
5. Refund processing racing payout-attempt claim: refund wins first and reduces eligibility, or claim wins first and refund processing is rejected while the attempt is started. Resolve the provider outcome and retry refund processing afterward.
6. Unauthorized agent and unrelated-user calls to admin review, payout-start, failure, and confirmation RPCs.
7. Organizer reads of agent withdrawal/attempt/event tables, verifying no tenant access.
8. Direct authenticated table writes, verifying INSERT/UPDATE/DELETE are revoked.
9. Platform-admin read and mutation checks with and without `finance.withdrawals.view` / `finance.withdrawals.review`.

Run those tests only with authenticated staging sessions. The prepared SQL checks are not concurrency tests and have not been executed.

## 5. Updated staging deployment checklist

1. Confirm the target is a disposable staging project and record its migration history. Confirm the complete required chain through 095 and the final functions/RLS dependencies; do not infer database application from file presence.
2. Run Section A of the read-only Phase 10 preflight and export all result sets. Specifically identify every paid/processing withdrawal, debit mismatch, missing commission attribution, rejected debit, and negative commission residual.
3. If any legacy paid or processing withdrawal exists, stop. Obtain provider statements and finance sign-off; prepare a separately reviewed remediation only if needed. Do not edit the history or fabricate payout proof/debit rows.
4. Capture before-state exports of commissions (`id`, agent, organizer, amount, rate, status, available_at), withdrawals (all columns), and all withdrawal/reversal ledger rows. Preserve the export for comparison; do not write it back to staging.
5. Review the removal of the three-argument `request_agent_withdrawal` RPC and coordinate the client release. Freeze/disable withdrawal submissions during the database/frontend cutover.
6. Apply migration 096 to a restored disposable staging snapshot through the normal migration runner only after the history preflight is clear. Stop on any error; do not mark a migration as applied to bypass a dependency.
7. Run migration catalog/privilege checks, then Section B of the read-only Phase 10 script and existing Phase 9 test SQL. Confirm RLS, grants, permission keys, function search paths, and triggers from the actual catalog.
8. Run all Phase 9 behavioral cases and two-session scenarios, including concurrent payout claims, duplicate confirmations, and refund/claim races. Force an allocation/audit insert failure and verify the whole confirmation transaction rolls back.
9. Reconcile each test payout reference to the provider sandbox's settled receipt. Confirm failed attempt remains reserved, rejection releases reserve, and repeated confirmation cannot duplicate debit.
10. Compare post-run commission original fields and historical withdrawals against the saved pre-state exports. Reconcile every payout attempt, ledger allocation, event, and platform audit row.
11. Obtain finance/product approval for payout evidence, ambiguity/stuck-processing handling, legacy remediation, and recovery treatment. Only then approve staging and a controlled production rollout plan. No production migration is authorized by this audit.

## 6. Operational policy and unresolved decisions

Proposed handling is in [PHASE10_AGENT_WITHDRAWAL_PAYOUT_POLICY.md](PHASE10_AGENT_WITHDRAWAL_PAYOUT_POLICY.md). The unresolved financial decisions are:

1. Which provider record is acceptable evidence of settled payout, and where must the evidence be retained?
2. Does finance require two-person payout confirmation or other separation of duties?
3. How are ambiguous provider outcomes resolved without retrying a transfer that may already have succeeded?
4. Who owns legacy reconciliation and who approves a separate remediation migration?
5. What accounting/legal treatment applies to negative per-commission residuals after a refund following payout?
6. Are those residuals recoverable, waived, or settled externally? No automatic future-earnings offset or repayment terms are introduced.
7. What is the approved operational response to an under-backed request that remains processing after a refund reversal?
8. The proposed unique payout-reference index is global across confirmed references. Confirm that provider references are globally unique across all bank/Mobile Money channels; otherwise add a provider namespace column and use a composite unique key before staging.

## 7. Verification status

- **Verified from source:** migration 096 and relevant source definitions in migrations 032, 043, 088–095 were reviewed for dependencies, replacement, locks, permissions, RLS, and ledger calculations.
- **Migration defect corrected in source:** previous preflight could permit legacy paid rows without a successful-attempt/receipt model. Migration 096 now stops on any historical paid row and does not create financial records.
- **Prepared:** [test_phase10_agent_withdrawal_preflight.sql](supabase/manual/test_phase10_agent_withdrawal_preflight.sql) contains read-only historical and post-migration queries; the policy and checklist are prepared.
- **Not verified against a database:** migration SQL has not been run or parsed by a live PostgreSQL server; no actual historic rows, grants, policies, migration history, provider references, or concurrency outcomes are known.
- **Frontend build:** `npm.cmd run build` succeeded (exit code 0). Vite emitted a large-chunk warning; this is frontend validation only and does not validate migration SQL or database behavior.
- **Production:** no writes, migration execution, or data changes were performed.
