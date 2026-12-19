# Behavior primitives and visual system

Structure controls as behavior, semantics and visual parts. A button behavior owns activation and pressed state. A skin owns surface, typography and motion. Replacing the skin never removes keyboard behavior. The standard kit uses only public facilities.

## Baseline inventory

| Family | Minimum interaction contract |
|---|---|
| Button, icon button, toggle | press, drag-out cancel, Space release, Enter activation, disabled guard |
| Checkbox, radio group | mixed state, arrow navigation, one tab stop per group |
| Text field, password, search | selection, IME, placeholder, clear action, validation |
| Slider, range, progress | keyboard steps, min/max, semantic value, drag capture |
| Menu, select, combobox | roving focus, typeahead, dismissal, anchor flipping |
| Dialog, sheet, popover | modal scope policy, Escape, outside click, focus restoration |
| Tabs, split pane, tree | stable selection, keyboard resize, expand/collapse |
| Virtual table, list, grid | sort, range selection, realization, frozen headers |
| Tooltip, toast, banner | delayed appearance, accessible alternative, timeout pause |

## Theme resolution

Primitive tokens define raw colors, spacing, typography, radii and timing. Semantic tokens define surface, raised surface, primary content, muted content, accent, destructive and focus. Component variants reference semantic roles. Overrides inherit by subtree and affect only properties that read them. Detect cycles in token aliases. Distinguish a density change requiring measurement from palette changes affecting paint only.

Provide compact and comfortable densities. Text scales independently of fixed icons. Test 200% text, long translated labels, RTL mirroring and system font changes. Reserve button space for loading state to avoid layout jumps. Keep focus rings visible outside rounded clips.

## Example behavior trace

Press inside, move outside, move back, release inside → one activation. Disable during capture → cancel, zero activation. Replace skin during keyboard press → retain behavior identity. Delete control inside activation handler → subsequent release observes a stale handle and does nothing.

## Further design work

- [50 · A headless component kit through one command palette](50-behavior.md)
- [51 · Larger applications, modules and composition boundaries](51-composition.md)
