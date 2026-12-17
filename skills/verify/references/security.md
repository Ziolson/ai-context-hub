# Security — LLM Failure-Mode Checklist

Check touched security-sensitive code for these high-frequency defects:

## Auth & Secrets
- Passwords hashed with Argon2id, bcrypt (cost >= 12), or scrypt; failed login returns a generic error (no user enumeration).
- JWTs verify signature with explicit allowed algorithms (reject `alg: none`), check `exp`/`iss`/`aud`, keep access tokens short-lived, and never store secrets/PII in payload.
- Session cookies use `HttpOnly`, `Secure`, `SameSite`; session IDs use CSPRNG (never `Math.random()`).
- No secrets, tokens, or passwords in source code, URL query strings, error responses, or logs.

## Injection & Boundary Trust
- Parameterized queries everywhere; shell execution avoids string interpolation (use argument arrays like `execFile`/`subprocess.run([...])`, never `shell=True` with untrusted input).
- External URLs fetched server-side are guarded against **SSRF** (block private IPs `10/8`, `172.16/12`, `192.168/16`, `127/8`, link-local `169.254.169.254`, or enforce domain allowlist).
- File uploads validate type by **content/magic bytes** (not extension), enforce size caps, store with generated UUID names outside web root, and never execute uploaded files.

## Web & Abuse Protection
- Authenticated CORS never uses `Access-Control-Allow-Origin: *` or reflects arbitrary `Origin` headers.
- Auth, password reset, and expensive/unauthenticated endpoints have rate limiting.
- External inputs enforce explicit allowlist schemas and max lengths.
