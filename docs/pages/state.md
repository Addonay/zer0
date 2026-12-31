title: State
summary: Cells hold it, memos follow it, and reading one is what makes a view run again.
---
## Cells

A `zer0.Cell(T)` is a value that knows who reads it.

```zig
const volume = try zer0.Cell(f32).create(graph, 40);
try volume.set(60);
const now = try volume.get();
```

A cell is a small handle: copy it, put it in a struct, send it in an action. The value lives in the graph. Setting the value it already has does nothing.

{{methods cell.zig:Cell}}

## Memos

A `zer0.Memo(T)` is computed from cells and other memos. The function reads through `zer0.Reads`, which is how the memo knows what it depends on. It runs again when one of those changed and someone asks.

```zig
fn total(reads: *zer0.Reads, cart: Cart) anyerror!f32 {
    return try reads.get(cart.price) * try reads.get(cart.amount);
}

const sum = try zer0.Memo(f32).create(graph, cart, total);
```

## Showing state

There are three ways to show a cell, from the cheapest up:

| In a view | What a change does |
|---|---|
| `.bind(cell)` | Updates that one property. The view does not run. |
| `try v.read(cell)` | Runs the view, or the [scope](components) it is in, again. |
| `try v.peek(cell)` | Nothing. It only reads. |

Use `read` when the *shape* of the window depends on the value, and `bind` when only a property does. The switches here are bound: flipping one runs no view at all.

{{demo switch 240}}

## Several changes at once

Every action is one update, whatever it sets. Outside of one, `zer0.Tx` does the same: readers see all of the changes or none.

```zig
var tx = try zer0.Tx.begin(graph);
defer tx.deinit();
try tx.set(first, "Ada");
try tx.set(last, "Lovelace");
try tx.apply();
```

## State that is not a cell

Large or growing things, such as a list of documents, are often simpler as plain fields. Keep a cell that counts changes beside them, read it in the view, and raise it when they change. The [list](list) and [drag and drop](drag-and-drop) demos do that.
