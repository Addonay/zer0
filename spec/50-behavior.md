# A headless component kit through one command palette

The easiest place to hide poor architecture is a visually impressive demo wired directly to pointer callbacks. This example requires a reusable behavior to survive a skin change, a remote result arriving, keyboard input and assistive actions.

## Three layers

1. A state machine accepts normalized intent and returns logical effects. It knows IDs, selection, visibility and navigation. It knows nothing about fonts, pixels or shaders.
2. A component adapter binds state to a semantic tree, event routing and focus. It requests visibility, scrolling and actions by ID.
3. A skin supplies layout and paint. It can reuse the same behavior for a floating palette, docked search sidebar or compact selector.

[Rune's headless combobox](../.ref/rune/crates/rune-headless/src/combobox/mod.rs) explicitly separates navigation from visuals. Its [dialog](../.ref/rune/crates/rune-headless/src/dialog.rs) handles modal behavior without prescribing chrome. [AccessKit](https://accesskit.dev/) supplies an additional architectural reference for a platform-independent semantic tree. Reusing the concept does not require adding a Rust dependency.

## Public sketch

```zig
fn palette(v: *z.View(Action), m: Palette) !void {
    const modal = try v.dialog(.commands, .{
        .title = "Run a command",
        .open = m.open,
        .initial_focus = .query,
        .restore_focus = .previous,
        .dismiss = .close_palette,
    });
    const picker = try modal.combobox(.picker, CommandId, .{
        .query = m.query,
        .options = m.matches,
        .highlight = m.active_id,
        .selection = m.committed_id,
        .commit = .execute,
        .navigation = .{ .wrap = false, .skip_disabled = true },
    });
    try picker.input(.query, .{
        .placeholder = "Type a command",
        .leading_icon = .search,
    });
    try picker.options(.matches, .{
        .max_visible = 9,
        .row = CommandRow.view,
        .empty = "No matching commands",
    });
    try modal.shortcutHint(.hint, .{ .command = .execute });
}
```

The action names above stand for typed routes. An actual `execute` route must receive a CommandId and verify it against the latest application model. A result row may be highlighted without having been selected. A matching string is never the primary key.

## Navigation behavior

The [combobox pattern](https://www.w3.org/WAI/ARIA/apg/patterns/combobox/) and [modal dialog pattern](https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/) describe useful expected interactions. They are behavioral references, not instructions to expose web attributes directly to a native OS.

| Input | Guard | State change | External effect |
|---|---|---|---|
| Open | closed | remember previous focus, clear obsolete active ID | focus field after mount |
| Type | accepted text edit | update query revision | request debounced results |
| Down | list open | next enabled key | reveal active option |
| Up | list open | previous enabled key | reveal active option |
| Home or End | text is being edited | preserve field behavior | move caret |
| Enter | IME composing | no command state mutation | allow candidate handling |
| Enter | live enabled option | mark execution pending | dispatch one typed command |
| Escape | popup expanded | collapse without committing | restore previous query policy |
| Escape | modal only | dismiss | restore prior focus |
| Click outside | permitted dismissal | close once | consume matching release |
| Result refresh | current request | retain active key if possible | announce count if useful |

Focus remains in the editable field in the active-descendant model. The highlighted option has visual emphasis but cannot steal text input. A screen reader receives the correct relation and the ordinal within the whole collection. If a platform needs a different native representation, the adapter maps the same logical behavior.

## Selection race

Suppose the visible first row is “Open Folder”. A pointer press begins, the query refreshes, and the row slot now displays “Delete Project”. The release must not activate the new content. Track press target by generation, command ID and enabled status. A reordered item can follow the press only if the control's policy explicitly permits it. For a destructive command require a new deliberate activation.

## Nested overlays

A palette opened above a sheet creates a focus scope inside the sheet's scope. Only the top modal receives navigation. A menu anchored within the palette paints in a portal above clipping ancestors and remains in its logical ancestry for Escape. An outside press closes the deepest eligible overlay. Preserve the press sequence until release to prevent activating content behind a closing window. If the previous focus owner disappeared, use the nearest live scope default.

Calculate candidate popup placements against a safe viewport. Prefer requested side, then flipped side, then alignment change, then shift. If neither side has enough space, constrain its content height and expose scrolling. [Rune's floating geometry](../.ref/rune/crates/rune-headless/src/floating.rs) is a comparison source for these decisions. For nested menus [its safe-triangle implementation](../.ref/rune/crates/rune-headless/src/menu_aim.rs) suggests delaying sibling hover only while movement approaches the submenu. Cap the grace period. A keyboard user never waits for a pointer heuristic.

## Semantics and style

A custom skin can replace the active background with an animated outline. It cannot suppress the selected state or accessible name. Represent busy, disabled, active and selected independently. In high contrast use a solid boundary. Check focus visibility against sticky headers and clipping, referencing [WCAG 2.2](https://www.w3.org/TR/WCAG22/) as a design benchmark. System accessibility testing remains mandatory.

[Rune's semantic tree](../.ref/rune/crates/rune-a11y/src/tree.rs) separates changes by property group. Zer0 should emit a small diff for highlight movement instead of replacing all options. Never hold the UI tree lock while invoking OS callbacks. An action requested against an expired snapshot becomes a stale action and receives a coherent platform response.

## Conformance script

Open using only the keyboard, type a partial Japanese phrase, confirm a candidate, move the highlight twice, change the theme, scroll with a trackpad and press Enter. The candidate commit must insert once. Highlight must survive the theme switch. Exactly one command runs. On completion return focus to the surviving source control. Repeat with a late old search result and a hidden window. Export both the logical action log and platform semantic events.
