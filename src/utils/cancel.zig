//! Cancellation tokens arranged in a tree. Cancellation is an atomic flag
//! readable from any thread; linking and unlinking are single-threaded.
const std = @import("std");

pub const Error = error{Cancelled};

pub const Token = struct {
    cancelled: std.atomic.Value(bool) = .init(false),
    parent: ?*Token = null,
    first_child: ?*Token = null,
    next_sibling: ?*Token = null,
    prev_sibling: ?*Token = null,

    pub fn init() Token {
        return .{};
    }

    pub fn isCancelled(self: *const Token) bool {
        return self.cancelled.load(.acquire);
    }

    /// Cancel this token and every descendant.
    pub fn cancel(self: *Token) void {
        self.cancelled.store(true, .release);
        var child = self.first_child;
        while (child) |node| : (child = node.next_sibling) node.cancel();
    }

    /// Link under `parent`. The token must not already be attached.
    pub fn attach(self: *Token, parent: *Token) void {
        std.debug.assert(self.parent == null);
        self.parent = parent;
        self.prev_sibling = null;
        self.next_sibling = parent.first_child;
        if (parent.first_child) |old| old.prev_sibling = self;
        parent.first_child = self;
    }

    /// Unlink from the parent. A detached token keeps its cancelled state.
    pub fn detach(self: *Token) void {
        const parent = self.parent orelse return;
        if (self.prev_sibling) |prev| {
            prev.next_sibling = self.next_sibling;
        } else {
            parent.first_child = self.next_sibling;
        }
        if (self.next_sibling) |next| next.prev_sibling = self.prev_sibling;
        self.parent = null;
        self.next_sibling = null;
        self.prev_sibling = null;
    }

    /// Returns `error.Cancelled` when this token has been cancelled.
    pub fn checkpoint(self: *const Token) Error!void {
        if (self.isCancelled()) return error.Cancelled;
    }
};

/// Run a cleanup when the token is cancelled. The registration owns no
/// storage, so it cannot outlive the callback context.
pub fn deferCancel(token: *Token, context: anytype, comptime function: fn (@TypeOf(context)) void) void {
    if (token.isCancelled()) function(context);
}

test "cancellation propagates through the tree" {
    var root = Token.init();
    var child = Token.init();
    var grandchild = Token.init();
    var other = Token.init();
    child.attach(&root);
    grandchild.attach(&child);
    other.attach(&root);

    try std.testing.expect(!root.isCancelled());
    child.cancel();
    try std.testing.expect(child.isCancelled());
    try std.testing.expect(grandchild.isCancelled());
    try std.testing.expect(!root.isCancelled());
    try std.testing.expect(!other.isCancelled());
    try std.testing.expectError(error.Cancelled, grandchild.checkpoint());

    var detached = Token.init();
    detached.attach(&root);
    detached.detach();
    root.cancel();
    try std.testing.expect(!detached.isCancelled());
    try std.testing.expect(other.isCancelled());
    detached.checkpoint() catch unreachable;
}
