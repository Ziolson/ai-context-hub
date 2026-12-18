# Frontend — LLM Failure-Mode Checklist

Check touched UI code only for these high-frequency defects:

## State & Data Flow
- Derived values are computed during render, **not** duplicated into synchronized state (`useEffect` + `setState` chains are a red flag).
- Async views explicitly handle **loading, error, and empty** states — never render a blank screen or raw API error/stack trace.
- Server data lives in a server-state/query layer or local fetch hook, not dumped into global client store unnecessarily.
- Event listeners, timers, subscriptions, and abortable fetches clean up on unmount / re-run (no stale race conditions).

## Accessibility & Semantics
- Native interactive elements used (`<button>`, `<a href>`, `<label htmlFor>`) — no clickable `<div>`/`<span>` without keyboard handling and semantics.
- All interactive controls are reachable and operable via keyboard; focus outline is never removed without a visible replacement.
- Every `<img>` has meaningful `alt` (or `alt=""` if purely decorative); information is not conveyed by color alone.

## Security & Performance
- No unescaped user input injected via `innerHTML` / `dangerouslySetInnerHTML` (sanitize with an allowlist library like DOMPurify if HTML is required).
- Heavy routes/components or large dependencies are not pulled eagerly into the main bundle; images/embeds have explicit dimensions to prevent layout shift.
