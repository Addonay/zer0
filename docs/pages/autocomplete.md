title: Autocomplete
summary: A field that offers what the text could become.
---
{{demo autocomplete 320}}

The app does the matching, so it can be on names, on codes, or on a server. It gets each edit through `onChange`, and passes `options` for it.

## Keyboard

Up and Down mark an option, Enter takes it, Escape closes the list.

## Options

{{options AutocompleteOptions}}
