title: Form
summary: Fields with rules, and a button that minds them.
---
{{demo form 340}}

`ui.field` puts a label over a control and help or the problem under it, and ties them together for screen readers.

{{options FieldOptions}}

## The values

`z.Form` holds the values of a struct and knows which of them were changed. The struct has a default for each, and a function that says what is wrong with one.

A problem shows once its field was changed, or after `submit`, not while a form is still empty. `submit` returns false until nothing is wrong.

{{methods form.zig:Form}}
