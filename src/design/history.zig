//! Steps back and forward through what a value was.
const std = @import("std");

/// The last `steps` values of a `T`, to undo and redo changes with. It holds
/// them itself, so `T` is plain data: no pointers to things that change.
///
/// ```zig
/// size: zer0.History(f32, 64) = .init(60),
///
/// fn resize(self: *App, size: f32) void {
///     self.size.changeAs(.resize, size, self.window.now());
/// }
///
/// fn undo(self: *App) void {
///     _ = self.size.undo();
/// }
/// ```
pub fn History(comptime T: type, comptime steps: usize) type {
    if (steps < 2) @compileError("a history of less than two values has nothing to undo");
    return struct {
        const Self = @This();

        values: [steps]T,
        /// Tells the values apart, also once older ones are gone.
        ids: [steps]u64 = @splat(0),
        count: usize = 1,
        at: usize = 0,
        last_id: u64 = 0,
        saved_id: u64 = 0,
        /// What the newest value was changed by, and when.
        joined: ?struct { name: u64, ms: u64 } = null,

        /// Changes of one kind closer together than this are one step.
        pub const join_within_ms = 500;

        /// Starts with this value, and nothing to undo.
        pub fn init(first: T) Self {
            var self: Self = .{ .values = undefined };
            self.values[0] = first;
            return self;
        }

        /// What it is now.
        pub fn value(self: *const Self) T {
            return self.values[self.at];
        }

        /// A new value, as a step of its own. What was undone is forgotten.
        pub fn change(self: *Self, next: T) void {
            if (std.meta.eql(self.value(), next)) return;
            self.joined = null;
            if (self.at + 1 == steps) {
                @memmove(self.values[0 .. steps - 1], self.values[1..]);
                @memmove(self.ids[0 .. steps - 1], self.ids[1..]);
                self.at -= 1;
            }
            self.at += 1;
            self.count = self.at + 1;
            self.put(next);
        }

        /// As `change`, but changes called the same that follow each other
        /// quickly are one step: a whole drag, a word as it is typed.
        /// `now_ms` is `Window.now`.
        pub fn changeAs(self: *Self, comptime name: @EnumLiteral(), next: T, now_ms: u64) void {
            if (std.meta.eql(self.value(), next)) return;
            const wanted = comptime std.hash.Wyhash.hash(0, @tagName(name));
            const follows = if (self.joined) |last|
                last.name == wanted and now_ms -| last.ms <= join_within_ms
            else
                false;
            if (follows) self.put(next) else self.change(next);
            self.joined = .{ .name = wanted, .ms = now_ms };
        }

        fn put(self: *Self, next: T) void {
            self.last_id += 1;
            self.values[self.at] = next;
            self.ids[self.at] = self.last_id;
        }

        /// Whether there is something to undo.
        pub fn canUndo(self: *const Self) bool {
            return self.at > 0;
        }

        /// Whether there is something to do again.
        pub fn canRedo(self: *const Self) bool {
            return self.at + 1 < self.count;
        }

        /// Whether there was something to undo.
        pub fn undo(self: *Self) bool {
            if (!self.canUndo()) return false;
            self.joined = null;
            self.at -= 1;
            return true;
        }

        /// Whether there was something to redo.
        pub fn redo(self: *Self) bool {
            if (!self.canRedo()) return false;
            self.joined = null;
            self.at += 1;
            return true;
        }

        /// The value as it is now is on disk, or wherever it is kept.
        pub fn markSaved(self: *Self) void {
            self.joined = null;
            self.saved_id = self.ids[self.at];
        }

        /// Undoing back to what was saved counts as saved.
        pub fn isSaved(self: *const Self) bool {
            return self.ids[self.at] == self.saved_id;
        }
    };
}

test "changes of a kind are one step, and what was saved is known" {
    const t = std.testing;
    var size: History(u32, 3) = .init(1);
    size.changeAs(.drag, 2, 0);
    size.changeAs(.drag, 3, 100);
    size.changeAs(.drag, 4, 1000);
    try t.expectEqual(4, size.value());
    try t.expect(size.undo());
    try t.expectEqual(3, size.value());
    size.markSaved();
    try t.expect(size.undo());
    try t.expectEqual(1, size.value());
    try t.expect(!size.undo() and !size.isSaved());
    try t.expect(size.redo() and size.isSaved());

    // A change cuts off what was undone, and the oldest goes when it is full.
    size.change(5);
    try t.expect(!size.canRedo());
    size.change(6);
    try t.expect(size.undo() and size.undo());
    try t.expectEqual(3, size.value());
    try t.expect(size.isSaved() and !size.canUndo());
}
