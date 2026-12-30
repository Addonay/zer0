# Benchmarks

## Text areas

`zig build bench-text -Doptimize=ReleaseFast [-- LINES...]` runs the document
editor (`examples/document.zig`) through the whole app on the dummy GPU, so
these are CPU times without drawing on a real GPU. Each number is the median of
nine runs in microseconds; "open" and "clear all" are single runs.

AMD Ryzen 5 5625U, December 30, 2026.

| 10,000 lines, 556 KB | v0.7.0 | v0.8.0 |
|---|---:|---:|
| Open | 475,263 | 205,503 |
| Type a character | 318,900 | 4,088 |
| Enter | 329,929 | 4,582 |
| Undo | 325,453 | 4,746 |
| Move the caret | 53,143 | 636 |
| Repaint, nothing changed | 52,749 | 466 |
| Page down | 53,969 | 788 |
| Resize the window | 325,659 | 32,718 |
| Select all and delete | 2,441,635 | 9,806 |

| 1,000 lines, 55 KB | v0.7.0 | v0.8.0 |
|---|---:|---:|
| Open | 57,887 | 35,152 |
| Type a character | 30,018 | 734 |
| Repaint, nothing changed | 5,395 | 325 |
| Resize the window | 30,230 | 2,682 |

Opening and resizing still lay out every line. Doing that only for the visible
ones needs estimated heights for the rest.

## A page of widgets

`zig build bench-widgets -Doptimize=ReleaseFast` runs the widgets page
(`examples/widgets.zig`, 682 nodes) the same way and prints the time of a frame
by phase. Each number is the median of 60 frames, in microseconds, on the same
machine and day.

| Whole frame | v0.8.0 | after |
|---|---:|---:|
| Repaint, nothing changed | 545 | 361 |
| Pointer moves over things | 524 | 398 |
| Scroll | 634 | 473 |
| Type a character | 1,776 | 1,011 |
| Change the theme | 2,383 | 956 |
| Repaint after many rebuilds | 1,017 | 398 |
| Drag a divider | 2,729 | 1,087 |
| Resize the window | 1,327 | 709 |

What made the difference:

- Removing an entry from a `std` hash table leaves a marker that lookups walk
  over until the table is rehashed. Tables that live as long as the window are
  now tidied after removals (`core.table.tidy`).
- Rebuilding a page threw away the cells of its virtual grids and made them
  again, which also forced a layout.
- Colour conversions are remembered instead of calling `pow` for every node.
- Preparing a frame for the GPU copied 480 bytes of clip data for every painted
  operation; now only when a new draw starts.
