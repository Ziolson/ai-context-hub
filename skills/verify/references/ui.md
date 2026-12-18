# User Interfaces — LLM Failure-Mode Checklist

Applies to web, mobile, desktop, and terminal UI code:

## State & Lifecycle
- Derived values are computed from source state rather than duplicated into manually synchronized state fields/effects.
- Async views handle **loading, error, and empty** states explicitly — never render a blank/frozen view or leak raw internal errors to the user.
- Subscriptions, timers, observers, listeners, and in-flight async tasks cancel or clean up on view teardown/re-run (no memory leaks or stale out-of-order overwrites).
- Remote/server data is separated from truly global client UI state.

## Accessibility & Interaction
- Native platform controls are used with proper semantics, labels, and roles (no non-interactive container faking a button without focus/keyboard/assistive support).
- All interactive controls work via keyboard/focus navigation with a visible focus indicator.
- Informative images/icons have accessible descriptions; status is not conveyed by color alone.

## Safety & Responsiveness
- Untrusted text is never rendered as raw markup/HTML/rich-text without strict allowlist sanitization.
- Heavy work, large assets, or blocking I/O do not stall the UI thread or cause jarring layout shifts.
