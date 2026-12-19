# The Zig authoring model

Use ordinary functions and typed option structs. The original sketch below is a low-level recording option. For new application examples prefer the [parent writer API](39-authoring.md) with fallible operations. Avoid compiling a unique type for every combination of children. The sketches below describe contracts, not compiling examples.

    fn build(self: *Inbox, b: *ui.Builder) !void {
        const column = try b.beginColumn(.inbox, .{ .gap = 8 });
        defer b.end(column);
        try b.label(.heading, "Inbox", .{ .style = .title });
        for (self.visible) |mail| {
            try b.button(ui.key(mail.id), .{
                .label = mail.subject,
                .on_activate = self.open.bind(mail.id),
            });
        }
    }

begin returns a scope token tied to one builder epoch. end cannot allocate or fail. A mismatched close is a developer error. Application strings are borrowed during the call. Retained labels are copied or referenced through an immutable text handle. A bind operation stores a typed action payload by value and a generational target, never a pointer to a loop variable. Reject raw pointers inside automatic bindings unless the caller uses a documented lifetime adapter.

## State and effects

Read a signal through the current scope to subscribe. A plain snapshot read deliberately skips subscription. Event handlers may write signals, enqueue actions and request focus. Builders declare desired content and cannot write observed state. A post-commit effect starts once per dependency change and cleans up before replacement. Imperative drawing is available as a leaf that reports its measured size, ink bounds, optional hit shape and semantics.

## Low-level escape hatch

An embedded client supplies a clock, host event queue, device and redraw callback. The sequence is ingest, advance, prepare, encode, report presentation. Reject reentrant advance and double submission. High-level run wraps the same sequence. Expose clear errors for unsupported surfaces, device loss, invalid assets and allocation failure.

## API review exercise

Write a counter, keyed reorderable list, async search field and animated card before freezing naming. Count required boilerplate and generic instantiations. A custom control should be able to match built-in keyboard, focus and semantic behavior without private imports.

## Further design work

- [39 · Authoring real components in Zig](39-authoring.md)
- [51 · Larger applications, modules and composition boundaries](51-composition.md)
