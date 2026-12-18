# Backend, API & Database — LLM Failure-Mode Checklist

Check touched code only for these high-frequency defects:

## Authorization & Scoping
- Ownership/tenant check enforced at the **service/query layer** (`WHERE id = ? AND owner_id/tenant_id = ?`), not just route auth middleware (prevents IDOR).
- Unknown request fields rejected or stripped by schema validation; never pass raw `req.body` directly into ORM create/update.

## Transactions, Concurrency & Async
- No network/HTTP calls held open inside a DB transaction.
- Transactions wrap the use-case boundary and roll back on error.
- Queue/webhook consumers are idempotent (safe under duplicate or out-of-order delivery); events published after commit (or via outbox), not before.
- Startup fails fast on missing required env vars.

## Queries & Schema Safety
- No N+1 queries inside loops; list endpoints enforce a bounded `limit` (cursor pagination for large tables).
- No `SELECT *` on evolving tables; foreign keys and hot `WHERE` filters are indexed.
- Migrations are zero-downtime safe: no single-step column rename/drop/type-change on live tables; indexes added non-blockingly (`CONCURRENTLY` in Postgres); `NOT NULL` added with default/backfill.
- Timestamps stored in UTC (`TIMESTAMPTZ` / ISO-8601); money stored as integer minor units or fixed decimal — never float.
- Soft-deleted tables filter `deleted_at IS NULL` in all reads and use partial unique indexes.

## API Contracts & Errors
- `GET` has zero side effects; `DELETE` is idempotent (`204`/`404`, never `500` on repeat).
- Error responses use consistent shape without leaking stack traces, SQL errors, or internal class names.
- Caches define an explicit TTL and invalidation strategy and degrade safely when cold/unavailable.
