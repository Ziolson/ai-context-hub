# Services, Concurrency & Data — LLM Failure-Mode Checklist

Check touched service, I/O, or persistence code for these stack-agnostic defects:

## General Services, Concurrency & I/O
- **Authorization at domain boundary**: Ownership/tenant checks enforced in domain/storage logic, not only at the outer transport/route boundary (prevents IDOR).
- **Explicit input contracts**: Untrusted/deserialized payloads validated against an allowlist schema; never bind raw external fields directly onto internal or persisted models.
- **Resource & lock discipline**: Never hold locks, mutexes, or transactions open across network or slow I/O; always release handles, streams, files, and sockets on every error path.
- **Timeouts & cancellation**: Outbound network calls, subprocesses, and queue consumers set explicit timeouts and honor cancellation/shutdown signals.
- **Idempotency & ordering**: Async consumers, retries, and webhooks handle duplicate or out-of-order delivery safely; emit side-effect events after durable commit (or via outbox), not before.
- **Fail-fast config & clean errors**: Validate required runtime config/env vars at startup; keep external errors consistent without leaking stack traces, driver errors, or internal paths.
- **Safe reads, deletes & caches**: Read operations have no hidden side effects; deletes are idempotent; caches define explicit TTL/eviction and invalidation and degrade safely when cold.
- **Data types**: Store timestamps in UTC and monetary quantities as integer minor units or fixed-point decimals — never binary floating-point.

## Relational / SQL (Only if Applicable)
- **Transactions**: Wrap the use-case boundary and roll back cleanly on failure.
- **Queries & pagination**: Eliminate N+1 queries inside loops; enforce bounded limits (cursor/keyset pagination for large tables); avoid unbounded `SELECT *` on evolving schemas; index foreign keys and hot filter columns.
- **Live-safe migrations**: Avoid single-step rename/drop/type-change of actively read columns; create indexes non-blockingly where supported; backfill before enforcing `NOT NULL`.
- **Soft deletes**: Filter deleted rows in all queries and exclude deleted rows in unique constraints.
