# QPassa Phase 10 — Proposed Agent Payout Evidence and Exception Policy

**Status:** Proposed operational controls for finance/product approval. This document does not establish a repayment policy, grant permissions, or verify a transfer through a payment-provider API.

## Evidence required before confirmation

Before initiating an external transfer, an administrator must successfully claim the withdrawal with `begin_agent_withdrawal_payout`. This serializes payout initiation so another administrator cannot begin a competing transfer attempt. Only the operator holding that active attempt should submit the provider transfer, using provider-side idempotency controls where available. Then confirm only after the external bank or Mobile Money channel reports the transfer as **successful/settled**, not merely submitted, queued, or pending. Retain the provider-generated transfer reference and evidence that identifies the amount, currency, recipient/destination, and completion result. The confirmation reference entered in QPassa must match the provider record and must be unique for the successful payout.

The proposed database stores the attempt identity, confirmed reference, actor, and append-only transition events, but does not store or independently verify a provider receipt. An attempt's identity fields are fixed; its state may transition once from started to failed or confirmed, with each transition separately audited. Finance must approve the acceptable evidence source and secure retention location before staging sign-off. Do not treat the agent's receiving destination, an internal withdrawal UUID, a screenshot without a verifiable provider reference, or an admin click as proof of settlement.

New requests must include the recipient destination for either Mobile Money or bank payout. If a legacy request has no destination, reject it with a reason and ask the agent to submit a new request with complete details; do not infer or overwrite the destination during migration.

## Authority to confirm

Only an authenticated platform administrator whose database permission check accepts `finance.withdrawals.review` may move a request into processing, record a failed attempt, reject it, or confirm a successful payout. The confirmation RPC must be used only after external settlement and must include the provider-generated reference. Organizer accounts and agents cannot confirm payouts. A second-person review is not encoded by the proposed migration; finance must decide whether separation of duties is required.

## Failed transfers and retries

- Claim each attempt before the external submission. Record a confirmed provider failure against that same attempt UUID, with the failure reason and provider reference when one exists.
- A failed attempt is not a debit and does not change the withdrawal to `paid`.
- Keep the withdrawal `processing` and its funds reserved while the external outcome is known to have failed but the request remains open.
- Retry only after resolving the prior attempt. Each retry gets a new database attempt key and a new begin/claim operation; use the provider's own idempotency controls where available.
- If provider status is ambiguous or a transfer may have succeeded, pause. Reconcile with the provider before retrying, rejecting, or confirming so the agent is not paid twice.

## Stuck processing requests

The authorized finance operator checks provider status and the recorded attempt/event history. A `started` attempt has no automatic expiry: if no transfer occurred and the provider confirms failure, record that failure against the same key; if the request remains eligible, retry with a new attempt key. If the request should not proceed, reject it with a reason after reconciling the attempt; this releases the reservation without recording a payout debit. If provider settlement cannot be established, leave it processing/reserved and escalate rather than marking it paid, recording a false failure, or silently releasing its balance. No automatic timeout or cancellation is introduced.

## Historical discrepancies

Before migration 096, export the read-only Phase 10 preflight results for all withdrawals, commission ledger rows, commissions, and available external payout statements. Reconcile each legacy paid row's requested amount, attributable ledger debits, commission ownership, destination, and external transfer receipt. Any missing, partial, excessive, mismatched, or unverifiable item blocks migration approval. Preserve the source rows and receipts; do not insert balancing ledger rows or fabricate payout attempts. Finance must approve a separately reviewed remediation plan/migration before the Phase 10 migration is retried.

## Refunds after payout and recovery balances

A post-payout refund reversal remains attached to the original commission. Report the resulting per-commission negative residual as a recovery-review balance. Do not offset it automatically against another commission or future earnings, and do not initiate an agent charge, collection, or repayment schedule from this technical migration. Finance/product must decide whether the residual is recoverable, waived, settled externally, or handled by another documented process.

## Required sign-off

Finance/product must approve (1) acceptable provider evidence and its retention location, (2) whether a second person must verify payouts, (3) handling of ambiguous or stuck provider outcomes, (4) historical discrepancy escalation ownership, and (5) the legal/accounting treatment of post-payout reversal residuals. These decisions are blockers; the migration does not choose them.
