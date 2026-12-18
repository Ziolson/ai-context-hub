# Services, Concurrency & Data — LLM Failure-Mode Checklist

Check touched service, I/O, or persistence code for these stack-agnostic defects:

## Authorization & Input Contracts
- Ownership/tenant authorization enforced in the **domain/query layer**, not only at the outer transport/route boundary (prevents IDOR).
- Untrusted/deserialized payloads validated against an explicit allowlist schema; never bind raw external fields directly onto persistence models.

## Concurrency, Resources & Transactions
- No network or slow external I/O held open inside a database transaction or lock/mutex.
- Transactions wrap the use-case boundary and roll back cleanly on failure; locks/handles/streams/files/sockets are always released on every error path.
- Network calls, subprocesses, and queues set explicit **timeouts** and honor cancellation/shutdown signals.
- Async consumers, retries, and webhooks are **idempotent** (safe under duplicate or out-of-order delivery); side-effect events emitted after commit (or via outbox), not before.
- Required runtime config/env vars are validated at startup (fail fast).

## Queries, Schema & Data Integrity
- No N+1 queries inside loops; collection queries enforce bounded limits (cursor/keyset pagination for large datasets).
- Avoid unbounded `SELECT *` on evolving schemas; foreign keys and hot filter columns are indexed.
- Schema migrations are safe for live upgrades: no single-step rename/drop/type-change of actively read columns; add indexes non-blockingly where supported; backfill before enforcing `NOT NULL`.
- Timestamps stored in UTC; monetary/financial quantities stored as integer minor units or fixed-point decimals — never binary floating-point.
- Soft-deleted entities filter deleted rows in all queries and exclude deleted rows in unique constraints.

## Error & Cache Discipline
- Read operations (`GET`, pure queries) have no hidden side effects; delete operations are idempotent.
- External error responses use a consistent structure without leaking stack traces, internal SQL/driver errors, or file paths.
- Caches define an explicit TTL/eviction and invalidation strategy and degrade safely when cold or unavailable.
