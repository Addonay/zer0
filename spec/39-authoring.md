# Authoring real components in Zig

The primary experience should feel like writing ordinary Zig with useful compiler diagnostics. A component is a function receiving a short-lived context and a value containing its inputs. Stateful behavior belongs to a scoped owner. No hook call index and no required inheritance. A design system should be able to wrap a button without duplicating the event system.

## A minimal feature

```zig
const z = @import("zer0");

const Counter = struct {
    count: z.Cell(i64),

    const Action = union(enum) {
        add: i64,
        clear,
    };

    pub fn init(owner: *z.Owner) !Counter {
        return .{ .count = try owner.cell(i64, 0) };
    }

    pub fn update(self: Counter, tx: *z.Tx, action: Action) !void {
        switch (action) {
            .add => |n| try tx.set(self.count, tx.get(self.count) +| n),
            .clear => try tx.set(self.count, 0),
        }
    }

    pub fn view(self: Counter, v: *z.View(Action)) !void {
        const row = try v.row(.controls, .{
            .gap = .{ .px = 8 },
            .align = .baseline,
        });
        try row.button(.minus, .{
            .label = "Decrease",
            .activate = .{ .add = -1 },
        });
        try row.number(.value, .{ .cell = self.count });
        try row.button(.plus, .{
            .label = "Increase",
            .activate = .{ .add = 1 },
        });
        try row.button(.reset, .{
            .label = "Reset",
            .activate = .clear,
        });
    }
};
```

Here `row` is a lightweight parent writer containing an epoch and an index. Children attach to that parent without a mutable ambient stack. Sibling order is insertion order for that writer. No call to end, no tuple of heterogeneous children and no heap allocation per description. A failed call invalidates the entire staged build. In the default model a writer cannot be reused after the enclosing evaluation returns.

`row.number` is deliberately a binding. A press updates the text record and any geometry depending on its advance. It does not reconstruct the buttons. An application that needs to switch between two completely different arrangements can use `v.read(self.count)` in a structural branch and accept the broader invalidation.

## Explicit typing at the edge

There is no general implicit conversion from an arbitrary Zig value to a binding. The canonical spelling uses a tagged input. Convenience helpers may be added after checking diagnostics and code size.

```zig
pub fn Input(comptime T: type) type {
    return union(enum) {
        fixed: T,
        cell: Read(T),
        track: Track(T),
    };
}

const Surface = struct {
    fill: Input(Color),
    opacity: Input(f32) = .{ .fixed = 1 },
    padding: Insets = .zero,
};

const appearance: Surface = .{
    .fill = .{ .cell = palette.panel },
    .opacity = .{ .track = reveal },
    .padding = .all(16),
};
```

`Read(T)` contains a typed ID. A read-only handle has no mutation method. A `Cell(T)` supplies an explicit `readOnly()` conversion. Numerical properties with incompatible units get distinct types. Do not accept a duration where a length belongs. Specify a property category on the destination slot. Binding a track to a property that requires shaping must opt into the expensive path.

## Stable keys without magic

An enum literal such as `.controls` in the compact examples is a desired ergonomic spelling. One implementation accepts an inline key parameter and specializes a tiny front end on its type. A fully explicit form is `Key.name("controls")` or `Key.item(mail.id)`. Lower both immediately to one concrete Key. Validate name collisions at interning time. Different key namespaces never compare equal by hash alone.

```zig
const list = try v.column(z.Key.name("results"), .{});
for (items) |item| {
    const row = try list.row(z.Key.item(item.id), .{});
    try row.label(.title, item.title, .{});
    try row.button(.open, .{
        .label = "Open",
        .activate = .{ .open = item.id },
    });
}
```

A loop of 100,000 rows should use the virtual source contract, not this eager form. A runtime array length changes the number of records, never the type of the parent. Reordering does not alter a row's identity. A repeated child name is legal across different parents.

## Local state without positional hooks

```zig
const owner = try v.scope(.details);
const expanded = try owner.remember(.expanded, bool, false);
if (v.read(expanded.readOnly())) {
    const extra = try v.column(.extra, .{});
    try details(extra, props.item);
}
```

`remember` looks up a slot using owner and key. Its initializer runs only on first successful mount. The example passes a trivial value, while expensive initialization takes a factory and a payload. A failed staged mount destroys new state without calling live effects. Requesting the same key with another type is a deterministic error. Removing a conditional read does not change the meaning of later slots. Release happens when the explicit scope disappears. Persisting state past unmount is an application choice.

## Child action mapping

A reusable picker should not know about its parent's entire message union.

```zig
const PickerAction = union(enum) { choose: ProjectId, cancel };
const ShellAction = union(enum) {
    project: PickerAction,
    save,
    quit,
};

fn wrap(a: PickerAction) ShellAction {
    return .{ .project = a };
}

const child = try v.child(.projects, PickerAction, wrap);
try Picker.view(child, projects);
```

The adapter can erase a typed mapping function into a dispatch entry known to the component descriptor. An action carries a destination generation. Invoking an old entry after replacement returns stale. Large action payloads use an owned buffer or a resource handle. An event cannot retain a borrowed pointer to a stack capture.

## Custom controls without a separate widget universe

```zig
const item = try v.control(.favorite, .{
    .behavior = .toggle,
    .name = "Favorite",
    .checked = .{ .cell = props.favorite },
    .activate = .toggle_favorite,
});
try item.icon(.symbol, .star, .{
    .tint = .{ .cell = props.star_color },
});
try item.focusRing(.ring, .{ .offset = 3 });
```

The control supplies semantic role, focus policy and activation behavior. The icon is decorative. Exposing both as actionable would duplicate screen reader stops. A theme may adjust shape and spacing while the behavior remains mounted. A busy state can suppress duplicate activation while preserving focus. Disabled and busy have different announcement semantics.

## Crossing into concrete storage

Lower typed wrappers into a concrete record consisting of parent index, key, kind, ranges for properties and handlers, and a source marker when diagnostics are enabled. A fixed-size inline payload may contain only a value whose alignment and lifetime have been checked. For larger values store a typed pool index. Never use a raw byte comparison as semantic equality for padded Zig structs. Require explicit equality for nontrivial domain values.

The retained store owns copied text or immutable handles. The transient writer may refer to caller memory only until the documented call boundary. A debug mode scribbles over temporary buffers after recording. A test builds labels from the same reused stack buffer and checks that every retained label is distinct.

## Failure diagnostics as part of the API

| Mistake | Expected report | Remedy |
|---|---|---|
| Repeated sibling key | parent path and both source locations | key by persistent item ID |
| Updating a cell during view construction | active scope, signal and phase | send an action or derive a value |
| Binding a track to layout accidentally | property and estimated invalidation | opt in to live layout or animate a transform |
| Escaped builder | expected and observed epoch | retain a model handle instead |
| Unnamed actionable icon | semantic path and missing field | supply visible label or accessible name |
| Posting an action after close | stale destination counter | usually benign, inspect owner cancellation |

## Acceptance for the authoring prototype

Build the counter twice, once using the ergonomic names and once using fully explicit keys and input tags. Compare generated operations and diagnostic quality. Introduce a misspelled property, wrong action type and wrong signal value. Errors should point into application code. Measure emitted code and incremental compilation for 1, 50 and 500 repetitions of the same layout. If a convenience wrapper instantiates code proportional to the number of unique children, keep it in examples until a cheaper lowering exists.
