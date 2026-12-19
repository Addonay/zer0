# Constraint solving and placement

Desktop geometry uses logical pixels. A constraint axis is min plus optional max. Missing max means unbounded. Reject NaNs, negative sizes and inverted ranges at the API boundary. Intrinsic min-content and max-content are explicit queries, distinct from measuring with zero available space.

## Box semantics

Declared width includes padding and border. Margins belong to parent placement. Resolve logical start/end using direction before distributing space. Percentages resolve against a definite parent content size. In an intrinsic pass with indefinite size treat percentage as auto and perform a definite pass only when the parent becomes definite. Report cyclic content dependencies with a node path.

## Row and column

Measure bases, subtract fixed gaps and margins, then distribute free space by grow factors. For a deficit use shrink weight times base size. Clamp violating items to bounds, freeze them and repeat with remaining space. If no eligible weight remains, honor overflow policy. Resolve alignment and baseline after final widths so wrapped labels have correct heights.

Worked case — 320 units, two gaps of 8, bases 100/100/80, grow 1/1/2. Free space is 24. If the first item is capped at 102, distribute 22 among the remaining weights 1/2. The final widths are 102, 107⅓ and 94⅔. Snap shared edges after placement, never each width independently.

## Other containers

Overlay measures in-flow children and positions anchored children afterward. Scroll measures content unbounded only on its scrolling axes. Grid starts with fixed, intrinsic and fractional tracks in that order. Spanning deficits distribute over eligible tracks. Explicitly document deviations from CSS Grid. Reserve a later conformance effort for dense placement and subgrid.

Cache by measurement mode, input constraints, direction, content version and inherited metric versions. A virtual row may be measured at two widths simultaneously. Test nested min/max, RTL baseline rows, long unbreakable labels, fractional DPI and near-zero space.

## Further design work

- [48 · Layout execution, adaptive composition and long lists](48-layout-engine.md)
