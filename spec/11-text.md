# Text shaping, fallback and rasterization

The application supplies validated UTF-8 or requests replacement of malformed sequences. Logical positions are byte offsets with affinity at wrap and bidirectional boundaries. Expose conversions to UTF-16 for host APIs. A byte offset, grapheme, shaping cluster and glyph index are separate types.

## Proposed pipeline

Start with a shared shaping path using HarfBuzz and a pinned Unicode implementation for segmentation, bidi and line breaks. Evaluate native shaping adapters against a corpus before accepting their variation. Discover fonts through Fontconfig, CoreText and DirectWrite. Use pinned test fonts when comparing layout across hosts. Record font fingerprints and fallback decisions.

1. Segment paragraphs and determine embedding levels. Split runs by style, script, language, direction and font coverage.
2. Prefer fallback covering the complete grapheme or joining context. Re-shape missing sequences with context. A replacement glyph is the final fallback.
3. Shape runs with features, variation axes and cluster mapping. Select legal wrap points from advances. Re-shape affected line boundaries where joining changes.
4. Reorder runs visually per line and build dual-direction caret maps. Align mixed fonts to a common baseline. Use advance for layout and ink bounds for clipping.
5. Rasterize visible glyphs into coverage or color pages. Use grayscale coverage on transparent or transformed layers. Preserve color emoji. Pin atlas pages through submission.

## Cache keys

Shape by text identity plus verified range, face generation, size, axes, language, script, direction, features and relevant surrounding context. Wrap by shape result, width, line metrics and truncation policy. Rasterize by face, glyph, physical size, hinting, subpixel phase and palette. A color change should not reshape ordinary text.

## Corpus

Arabic joining across wraps, Hindi conjuncts, Hebrew numbers in Latin text, Thai breaks, CJK punctuation, decomposed accents, emoji family sequences, tab stops, variable weight and code ligatures. Check selected rectangles and hit-to-caret round trips in addition to screenshots.

## Further design work

- [49 · An editable text pipeline that survives real input](49-text-engine.md)
