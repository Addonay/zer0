title: Form
summary: Fields with rules, and a button that waits for them.
---
{{demo form 340}}


`zer0.Form` holds the values, copies the text, and knows which fields were touched. `form.formField` puts a label over a control and the problem under it, and ties them together for screen readers.

A problem shows once its field was changed, or after `submit`, not while a form is still empty. `submit` returns false until every rule passes. After the real sending, `finishSubmit(null)` says it went well, and `finishSubmit("Try again")` that it did not.

{{methods form.zig:Form}}

## Without a form

`v.formField` is only the label, the help and the problem:

{{options FormFieldOptions}}
