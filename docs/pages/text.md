title: Text
summary: Words, headings and wrapping.
---
{{demo text 260}}

How it looks is all in its [style](styling): `s.text(.xl)`, `s.font(.semibold)`, `s.fg(.muted)`. It is one line unless the style says `wrap()`, or `lines(2)` for two at most.

`heading` is for screen readers, which can jump from one to the next. `ui.number` shows a whole number and `ui.fmt` makes text of anything.

## Options

{{options TextOptions}}

## Several styles in one paragraph

{{demo rich_text 240}}

{{options RichTextOptions}}
{{options data.zig:Span}}

## Links and keys

{{demo link 200}}

{{options LinkOptions}}
