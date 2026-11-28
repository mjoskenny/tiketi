# QPassa Phase 10.1 — Withdrawal Readiness Audit

**Audit date:** 2026-11-22  
**Scope:** Phase 10 historical/post-migration preflight, complete migration 096, migrations 032/043/089–095/097, agent withdrawal, refund, commission ledger, platform-admin RPCs, and prepared test coverage.  
**Database status:** Static source review only. No migration, SQL, staging database, or live RPC test was executed.

## Executive recommendation

**Migration 096 is not ready for staging application approval.** Source inspection confirms useful atomic, locking, idempotency, authorization, and append-only patterns, but approval remains blocked by:

- **Critical:** Migration 096 intentionally aborts when any historical `paid` or `processing` withdrawal exists, or when a malformed withdrawal ledger entry exists. Legacy paid/processing rows therefore require completed read-only reconciliation and an approved finance remediation decision before migration retry.
- **High:** Provider payout-reference semantics are unresolved. Migration 096 assumes one global unique confirmed reference and does not add provider identity or normalize case. This is not yet established provider behavior.
- **High:** No database executed or staging concurrency test has verified row locks, triggers, grants, RLS, migrations 088–096 ordering, or atomic confirmation allocations.
- **High:** Crash recovery is safe only in the sense that the `started` attempt and reservation remain unresolved; it is not safe for automatic retry or rejection and requires an authorized reconciliation workflow plus independent provider evidence.

## Files inspected

- `supabase/manual/test_phase10_agent_withdrawal_preflight.sql`
- `supabase/migrations/096_agent_withdrawal_lifecycle.sql`
- `PHASE10_AGENT_WITHDRAWAL_PREFLIGHT.md`
- `PHASE10_AGENT_WITHDRAWAL_PAYOUT_POLICY.md`
- `supabase/manual/phase9_agent_withdrawal_behavior.md`
- `supabase/manual/test_phase9_agent_withdrawal_lifecycle.sql`
- `supabase/manual/test_phase9_agent_withdrawal_concurrency.sql`
- `PHASE9_AGENT_WITHDRAWAL_AUDIT.md`
- Relevant migrations: 032, 043, 060, 066, 088–095, 097
- Agent/admin/withdrawal UI code and existing refund/commission implementations

## Changes made

### Read-only preflight hardening

The preflight SQL now:

- Preserves all useful historical inventory and reconciliation reports.
- Adds A10 for paid/processing withdrawals with missing or whitespace-only destinations.
- Distinguishes recipient destinations from external transfer proof.
- Reports paid withdrawals with missing, partial, excessive, positive, or mismatched ledger debit totals.
- Retains mismatched-agent/commission, rejected-payout-debit, orphaned-ledger, duplicate-destination, and negative-residual checks.
- Corrects B1 to compare confirmed attempt amount, normalized nonblank references, total and attributable debit, positive withdrawal entries, and inconsistent allocation links.
- Adds B2 for duplicate normalized confirmed references and blank confirmed references under the migration's actual global-index model.
- Adds failed-attempt, terminal-status, reservation-coverage, and recovery checks.
- Strengthens B7 with LEFT JOIN coverage and detects missing withdrawals, wrong status, amount mismatch, missing actor, and multiple started attempts.

No preflight statement creates or changes data. A10 and B4/B7 comments identify human-investigation exceptions.

### Two-session matrix

The Phase 9 matrix was extended with explicit outcomes for the 14 required Phase 10.1 scenarios: two claims, same/different attempt keys, rejection, refund, crash ambiguity, failure/retry, duplicate confirmation/reference, post-payout refund, unresolved refund, revocation, cancellation race, and nonexistent withdrawal.

## Static review findings

### Confirmed protections — source verified

1. A payout attempt claim and the withdrawal row are serialized under the per-agent advisory lock and row lock.
2. The one-active and one-confirmed partial indexes are intended to enforce one `started`/one `confirmed` attempt per withdrawal.
3. Repeated same-key request/claim/confirmation operations have source-level replay logic.
4. Failed attempts transition once, and a failed row has no ledger debit path.
5. Successful confirmation, ledger allocations, withdrawal status, attempt status, event, and audit writes occur in one PL/pgSQL transaction.
6. Terminal attempt and event UPDATE/DELETE triggers protect the audit model.
7. The refund guard and refund reversal use the same per-agent advisory-lock key convention as payout operations.
8. New and payout RPCs use `auth.uid()`/`require_platform_permission`, fixed `search_path`, and scoped EXECUTE grants.
9. Direct client writes to withdrawal and payout tables are revoked and SELECT policies separate agents and admins.
10. Negative residuals remain ledger-visible and are not automatically offset or deducted elsewhere.

### Critical

- **C1 — Migration 096 aborts on all historical paid and processing withdrawals.** Source behavior is fail-closed, but staging cannot proceed until separate, approved historical reconciliation occurs. Legacy `payment_reference` is a destination, not payout evidence.
- **C2 — Database and live-RLS behavior is unverified.** Migration definitions can contain runtime type, privilege, trigger, function catalog, or migration-history defects that static source review cannot establish.

### High

- **H1 — Provider reference uniqueness is not resolved.** Migration 096 uses a global partial unique index, exact nonblank value, and no provider namespace. SQL normalization trims outer whitespace but does not normalize case or a provider-specific format. Failed attempts may contain provider references while the index applies only to confirmed attempts.
- **H2 — External success/failure ambiguity requires manual reconciliation.** Migration 096 leaves a crash-time `started` attempt unresolved. It has no provider status check and does not independently verify settlement. Automatic retry/rejection is not safe; this is source-verified, not an actual provider integration.
- **H3 — Revocation of an administrator can leave reconciliation blocked.** An active attempt is not cancelled or timed out. It remains in place until an authorized operator records failure or success, with no database-independent provider reconciliation mechanism.
- **H4 — Migration 096 has no explicit composite provider+reference uniqueness decision.** Finance/provider confirmation is mandatory if references are not globally unique.

### Medium

- **M1 — Rejection/cancellation actor and reason controls depend on function execution.** Direct table writes are revoked, but live table privileges and policies require staging catalog verification.
- **M2 — `CREATE TABLE IF NOT EXISTS` and `ADD COLUMN IF NOT EXISTS` are not proof of final object shape in a live database.** `pg_indexes`, constraints, and catalog checks must run against the actual staging snapshot.
- **M3 — The migration stop checks inspect only representative historical rows.** The read-only preflight must export and reconcile every paid/processing/malformed row before migration retry.

### Informational

- The migration does not upload or retain provider receipt documents. `payout_reference` alone is database evidence entered by an authorized operator, not independent settlement proof.
- It does not implement two-person payout approval. Existing review, claim, failure, and confirmation permissions are all the same `finance.withdrawals.review` key unless finance chooses a separate policy.
- No automatic timeout or refund recovery deduction is introduced.

## Payout claiming and crash recovery

**Source-inspection conclusion:** Payout claiming is designed safely: claim is atomic under the per-agent lock/row lock, only processing withdrawals are claimable, and one active/confirmed partial index constrains duplicate claims. The external outcome is not confirmed at claim time.

**Crash conclusion:** A successful external transfer followed by application crash leaves the withdrawal `processing` and attempt `started`, without ledger debit or paid status. This avoids false paid state and prevents a second claim and refund finalization while unresolved, but it requires manual authorized provider reconciliation. Automatic retry or timeout release would be unsafe without independent provider evidence.

## Provider evidence decision

Provider evidence and reference uniqueness remain unresolved. Confirm:

- Which provider record proves settlement.
- Whether the payout reference is globally unique or provider/channel-scoped.
- Whether case and whitespace are semantically normalized.
- Whether failed attempts may reuse references.
- Whether provider reference, transfer ID, destination, amount, currency, and settlement time must be retained.

The current global exact-reference partial index can stand only if finance confirms global provider-reference uniqueness. If references are provider-scoped, Migration 096 requires a provider column and composite unique index before staging approval.

## Authorization findings

Source review confirms `finance.withdrawals.review` protects claim/failure/confirmation/rejection RPCs, `finance.withdrawals.view` protects admin reads, agents use own-row RLS, and direct table writes are revoked. Organizers receive no agent withdrawal read policy. Live grants, role membership, permission replacement behavior, function ownership, and RLS still require staged catalog/session testing.

`SECURITY DEFINER` functions in migration 096 use `search_path = public, pg_temp`; migration 096 and the trigger guard revoke public/anonymous/authenticated direct function access where appropriate. Privileged calls still rely on `auth.uid()` and `require_platform_permission` checks.

## Historical reconciliation blockers

Migration 096 itself blocks every historical `paid` or `processing` withdrawal and malformed withdrawal ledger entry. Finance must export and reconcile:

- Legacy withdrawal ID, agent, amount, destination, status, timestamps.
- Commission-attributable debit, total debit, mismatches, positive entries, and source commission ownership.
- External provider transfer settlement reference and evidence.
- Rejected withdrawals carrying debits.
- Orphaned or malformed withdrawal ledger entries.
- Negative residual commissions.
- Any missing or whitespace-only destination.

No balancing ledger, payout attempt, or destination/receipt may be fabricated. A separately reviewed remediation is required if history is incomplete.

## Staging test requirements

Before any staging migration, prepare a disposable snapshot and execute:

1. Migration chain and catalog checks through 096.
2. Section A preflight for all historical rows; stop on paid/processing/malformed evidence.
3. Finance sign-off and approved separate historical remediation if any exists.
4. Two simultaneous claims; same/different attempt keys; claim/rejection/refund races.
5. External-success crash simulation without confirmation, then only authorized reconciliation.
6. Failure, retry, duplicate confirmation, and duplicate reference tests.
7. Refund after payout and refund while unresolved; verify reversal residual without future offset.
8. Revoke/re-add administrator permission during active attempts.
9. Agent cancellation races and nonexistent-attempt probes.
10. Direct-write, RLS, organizer isolation, grant, trigger, index, and search-path catalog tests.

## Final deployment recommendation

**Not ready for staging simply as a source-approved migration.** The source implementation contains important payout safety mechanisms, and crash state is fail-closed rather than automatically released or retried. However, staging must remain blocked until historical reconciliation is complete, provider uniqueness/evidence is approved, and migration/privilege/concurrency behavior is executed against a disposable staging database.

No database, RLS, concurrency, or financial invariant validation has passed in this audit.