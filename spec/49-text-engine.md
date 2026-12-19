# An editable text pipeline that survives real input

Text is a set of mappings between logical data, user-visible editing units, shaped output and host protocol coordinates. A single integer called index inevitably becomes ambiguous. This chapter specifies where each conversion lives.

## Representation and position types

```zig
const BytePos = struct { value: u64 };
const Utf16Pos = struct { value: u64 };
const GraphemePos = struct { value: u64 };
const Caret = struct {
    byte: BytePos,
    affinity: enum { upstream, downstream },
};
const Selection = struct {
    anchor: Caret,
    active: Caret,
    revision: DocumentRevision,
};
const Hit = struct {
    caret: Caret,
    line: VisualLineId,
    local_rect: Rect,
    layout_revision: LayoutRevision,
};
```

Keep anchor and active end even when normalized ranges are needed for replacement. Reversing a selection changes the direction of the next shift-arrow operation. A byte offset at a wrapped line boundary may have two valid visual positions. [Parley's selection API](https://docs.rs/parley/latest/parley/editing/struct.Selection.html) is a useful precedent for indexing with affinity.

## A precise test string

Use the five Unicode scalars A, U+1F600, e, U+0301 and Z. The accent is a separate combining mark. Do not normalize this fixture on input. Its rendered appearance may resemble a single precomposed letter.

| Boundary | UTF-8 bytes | UTF-16 units | Extended graphemes before boundary |
|---|---:|---:|---:|
| Before A | 0 | 0 | 0 |
| After A | 1 | 1 | 1 |
| After emoji | 5 | 3 | 2 |
| After e, before accent | 6 | 4 | inside third grapheme |
| After accent | 8 | 5 | 3 |
| After Z | 9 | 6 | 4 |

UTF-16 offset 2 is inside a surrogate pair. UTF-8 offset 6 is a scalar boundary but not a normal cursor stop. The adapter must distinguish an invalid encoding position from an editing boundary. Ordinary backspace after the accent removes bytes [5,8). An explicit host replacement range may have different semantics. Validate its encoding and revision before mutation. Never round a destructive range silently into adjacent text.

## Paragraph preparation

1. Obtain an immutable paragraph slice with document revision and style spans. Preserve the map between logical source and generated displays such as bullets, inline objects and folded ranges.
2. Determine paragraph direction and embedding levels using [Unicode UAX #9](https://www.unicode.org/reports/tr9/). Do not reverse the input string. Isolates and numbers require run-aware handling.
3. Obtain grapheme and word boundaries using [UAX #29](https://www.unicode.org/reports/tr29/) with documented locale tailoring. [Rune's segmenter](../.ref/rune/crates/rune-text/src/segmenter.rs) illustrates the difference between platform dictionaries and rule-based fallback. Record the actual segmentation provider.
4. Intersect script, language, direction, feature and font runs. Preserve shaping context across visual styling boundaries where possible. A change in foreground color alone should not split a required ligature.
5. Shape to glyph IDs, advances, offsets and source clusters. Missing glyphs can require reshaping more than one code point. Resolve a font for a whole joining sequence where possible. Record when the font registry changes fallback decisions.
6. Combine [UAX #14](https://www.unicode.org/reports/tr14/) line opportunities with width, whitespace policy, explicit hard breaks and UI truncation. Reconsider breaks if boundary reshaping changes advances. Bound retries and report an explicit overlong cluster rather than looping.
7. Build visual runs, line metrics and caret maps. A hit inside a ligature should resolve consistently with the available caret data. Biased fallback placement must remain monotonic within a directional run.
8. Rasterize only visible glyphs. Text selection, accessibility and navigation use layout geometry, not the subset of glyphs resident in an atlas.

## Editing adapter

```zig
const editor = try v.editor(.composer, .{
    .document = model.draft,
    .selection = model.selection,
    .wrap = .word_then_grapheme,
    .min_lines = 1,
    .max_visible_lines = 8,
    .placeholder = "Ask about this project",
    .on_edit = .draft_changed,
});
try editor.command(.submit, .{
    .key = .enter,
    .modifiers = .none,
    .when = .outside_composition,
});
try editor.command(.insert_newline, .{
    .key = .enter,
    .modifiers = .shift,
    .when = .outside_composition,
});
```

When an input method owns Enter, a candidate commit must not submit the message. Dispatch the platform text session first. The model updates through one accepted edit transaction. A key event may initiate a command but does not duplicate the same text commit. Separate input actions from application shortcuts. Never use a timing heuristic to deduplicate letters.

## Composition as a temporary document projection

[Rune's IME model](../.ref/rune/crates/rune-edit/src/ime.rs) includes preedit clauses and reconversion. Treat marked text as a separate projection over an original replacement range. A composing session stores focus token, document revision, original selection, marked UTF-8, selection inside the marked text, optional clause ranges and host transaction serial.

| Incoming event | Apply | Undo |
|---|---|---|
| Begin | capture original range, start session | none |
| Update | replace marked projection, reflow affected lines | none |
| Commit | replace original range once with accepted string | one group |
| Cancel | remove overlay, restore surviving original selection | none |
| Reconversion | validate requested existing text and start marked replacement | defer |
| Unrelated document edit | rebase range via document mapping, or cancel | separate group |
| Duplicate or stale serial | ignore after completing host bookkeeping | none |

A host can send more than one logical operation in a batch. Translate at the adapter boundary and apply the protocol's order. A committed prefix and new preedit may coexist. Empty marked text must not accidentally delete an unrelated selection. If a host requires synchronous caret geometry while reflow is pending, provide the last valid rectangle tagged with its revision and schedule an update.

## Platform boundaries

- [Wayland text-input-v3](https://wayland.app/protocols/text-input-unstable-v3) has a surrounding-text limit of 4,000 bytes. Choose a valid UTF-8 window containing the cursor and selection where possible. Store its document base offset. If the selected text cannot fit, use the supported no-context path instead of sending inconsistent offsets. Coalesce pending changes until the protocol's completion boundary. When SDL owns the session, do not register a second competing text client.
- [AppKit NSTextInputClient](https://developer.apple.com/documentation/appkit/nstextinputclient) is the native integration surface to test for marked content, range queries and candidate location. Use UTF-16 conversions and screen coordinate conversion in the adapter. A translated window on another monitor must change the candidate rectangle even if layout did not change.
- [Windows Text Services Framework](https://learn.microsoft.com/en-us/windows/win32/tsf/text-services-framework) is a native integration option. Centralize the edit path when composing and when receiving text messages. Validate selection movement, surrogate pairs and geometry on a mixed-DPI desktop. Keep [DPI-awareness handling](https://learn.microsoft.com/en-us/windows/win32/hidpi/high-dpi-desktop-application-development-on-windows) out of document indexing.

## Large documents and accessibility

Use checkpoints per rope leaf or bounded byte interval to map bytes to UTF-16, scalar and newline counts. Update only affected leaves and ancestor aggregates. [Rune's large text support](../.ref/rune/crates/rune-a11y/src/long_text.rs) uses checkpoints to avoid exposing enormous per-character subtrees. Use a short-lived query snapshot with a bounded lifetime. Supply offscreen ranges from the document, not a screenshot of visible text.

For a password control, suppress surrounding context when supported and provide masked accessibility values according to platform policy. Do not expose actual values in replay traces, inspector panels or error reports. Prevent copying the cleartext through a generic selection action.

## The rewrap oracle

[Rune's rewrap tests](../.ref/rune/crates/rune-text/src/rewrap_tests.rs) capture geometry down to positioned glyphs. Build the same paragraph at width 600, rewrap to 370, then return to 600. Compare each result with an independent cold layout. Verify byte ranges, glyph IDs, offsets, baseline, inline boxes, retained trailing whitespace and both affinities. Test a fallback font arriving between the two widths. A visually similar image with a different caret stop fails.
