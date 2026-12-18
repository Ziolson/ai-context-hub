# Security — LLM Failure-Mode Checklist

Check touched security-sensitive code for these language- and cloud-agnostic defects:

## Auth & Secrets
- Passwords hashed with Argon2id, bcrypt (cost ≥ 12), or scrypt; failed auth returns a generic error (no account enumeration).
- Tokens/JWTs verify signatures with an explicit algorithm allowlist (reject unsigned/`none`), validate expiry/issuer/audience, keep access tokens short-lived, and omit secrets/PII from unencrypted payloads.
- Session IDs and tokens use a cryptographically secure RNG (CSPRNG); web session cookies set `HttpOnly`, `Secure`, `SameSite`.
- No secrets, keys, or credentials in source code, URL query strings, error responses, or logs.

## Injection, Path & Memory Boundaries
- Parameterized queries everywhere; external processes spawned via explicit argument arrays without shell string interpolation.
- File paths derived from untrusted input are canonicalized and verified to stay within the intended root directory (prevents path traversal).
- In native/low-level languages, buffer lengths, integer arithmetic, pointer lifetimes, and deserialization bounds are checked at every untrusted boundary.
- Server-side outbound requests to user-supplied URLs block private/loopback/link-local IP ranges (SSRF protection) or enforce an explicit host allowlist.
- File uploads validate content/magic bytes (not just filename extension), enforce size limits, store with generated IDs outside executable roots, and never execute uploaded payloads.

## Web & Abuse Protection
- Authenticated cross-origin policies never use wildcard `*` or reflect arbitrary `Origin` headers.
- Auth, reset, and expensive/unauthenticated entry points enforce rate limits and input size caps.
