# Editing, clipboard and IME

A text client exposes revision, selected range, surrounding text window, caret rectangle and replace transaction. The built-in small field owns a UTF-8 buffer. A document editor supplies an adapter that can answer bounded range queries without flattening the document.

## Composition protocol

On start retain the original selection and document revision. Updates replace marked text in a transient overlay and may carry underlines, clause ranges and internal selection. Commit performs one replacement and one undo unit. Cancel removes only the overlay. If an external edit crosses the marked range, cancel or explicitly rebase via the document adapter.

Never insert printable characters from both key-down and text-input callbacks. The text-service commit is authoritative. Route navigation to the input method while it owns the candidate session. Update candidate position after scroll, scale change and animation, converting window coordinates only in the host adapter.

## Selection and undo

Arrow movement uses visual caret stops, deletion defaults to an extended grapheme, word movement follows locale conventions. Preserve preferred column for vertical navigation. Merge adjacent typing by source, time and edit continuity. Break groups on paste, focus change, selection jump or composition commit. Password fields suppress plain text export, logs and exposed semantic values.

Clipboard read is asynchronous. Capture target generation and edit revision. If selection changed before arrival, reject stale insertion or use an explicitly supplied live anchor. Sanitize rich input to supported types and impose byte budgets.

## Gate

Test a Japanese candidate sequence, dead-key accent, Arabic selection crossing a bidi boundary, emoji deletion, paste after window close and composition during list reorder. Verify exact committed bytes, one undo, screen-relative candidate placement, and no duplicate text.

## Further design work

- [49 · An editable text pipeline that survives real input](49-text-engine.md)
- [50 · A headless component kit through one command palette](50-behavior.md)
