title: Text field
summary: One line of text.
---
{{demo text_field 240}}

`onChange` gets the whole text after each edit. Copy it, as a `TextBuffer` does, and pass it back as `value`: the field always shows what the app has, so an app can correct what is typed.

Selecting, clipboard, undo and input methods for other scripts are built in. `password` hides the text, and keeps it from the clipboard.

## Keyboard

Enter calls `onSubmit`, Escape calls `onCancel`.

## Options

{{options InputOptions}}
