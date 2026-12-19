# Semantics and inclusive interaction

Maintain a semantic tree independent of paint primitives. Each element exposes stable ID, role, accessible name, optional description, value, state, actions, logical relations, bounds and text capabilities. Decorative layers are hidden. A button containing text and an icon normally exposes one button. An icon-only control needs a name.

## Transaction and bridge

At commit compute a diff of insertions, removals, reorders, property changes, focus and announcements. Deliver removals before recycling IDs. Keep a read-only snapshot for reentrant assistive queries. Dispatch actions on the UI thread and validate generation again. Map to AT-SPI, NSAccessibility and UI Automation. Coalesce redundant updates without losing a meaningful focus transition.

Use sampled bounds for moving interactive content. Do not emit name or focus changes for purely decorative movement. A modal excludes background controls from traversal. A virtual list reports total count, visible indices and a realization action. Keep active descendants discoverable across recycling.

## Defaults and review

Keyboard focus must remain visible across clipping and high contrast. Use a minimum design target of 4.5:1 for ordinary text and 3:1 for large text and essential control boundaries. Check composited backgrounds including gradients. Offer opaque and motion-reduced variants. Never encode success, failure or selection through color alone.

Ship a headless traversal test from the launcher through account setup and into the workspace. Repeat using actual screen readers on each platform. Verify escape, focus restoration, percent-value changes, live status announcements, text ranges and a viewport too small for the intended layout. Snapshot tests do not establish native bridge correctness.

## Further design work

- [50 · A headless component kit through one command palette](50-behavior.md)
- [49 · An editable text pipeline that survives real input](49-text-engine.md)
