//! Error set and structured diagnostic records for component authoring,
//! reconciliation, styling, overlays, and virtual collections
//! (spec/04-identity.md, spec/39-authoring.md, spec/51-composition.md).
const std = @import("std");
const ids = @import("ids.zig");
const source_loc = @import("source_loc.zig");

pub const Error = error{
    /// Two siblings under the same parent declared the same key.
    DuplicateKey,
    /// A `View` writer was used after its owning build epoch ended.
    EscapedBuilder,
    /// Attempted to mutate a reactive cell during view construction.
    WriteDuringBuild,
    /// A handle refers to an unmounted or generation-mismatched node.
    StaleMount,
    /// Expected a different component kind for an existing mount.
    KindMismatch,
    /// Actionable control (e.g. icon button) lacks both visible label and accessible name.
    UnnamedActionableControl,
    /// Style token dependency graph contains a cycle.
    TokenCycle,
    /// Style token reference could not be resolved.
    UnknownToken,
    /// Track bound to a layout-affecting property without explicit opt-in.
    /// Nonpositive row height or invalid virtual collection bounds.
    InvalidRange,
    /// Reorder/move index out of range.
    IndexOutOfBounds,
    /// Component or node pool capacity exhausted.
    CapacityExceeded,
    /// Handler destination generation expired before dispatch.
    StaleDestination,
    /// Allocation failure during staged build (live tree preserved).
    OutOfMemory,
};

pub const DiagnosticKind = enum {
    none,
    duplicate_key,
    escaped_builder,
    write_during_build,
    unnamed_actionable,
    token_cycle,
    layout_track_disallowed,
    stale_destination,
    stale_mount,
    kind_mismatch,
};

/// Fixed-buffer diagnostic payload so error reporting never fails due to OOM.
pub const Diagnostic = struct {
    kind: DiagnosticKind = .none,
    parent: ids.MountId = ids.MountId.invalid(),
    mount: ids.MountId = ids.MountId.invalid(),
    first_loc: source_loc.SourceLoc = .none,
    second_loc: source_loc.SourceLoc = .none,
    expected_epoch: u64 = 0,
    observed_epoch: u64 = 0,
    property: ids.PropId = 0,
    message_buf: [256]u8 = undefined,
    message_len: usize = 0,

    pub fn clear(self: *Diagnostic) void {
        self.kind = .none;
        self.parent = ids.MountId.invalid();
        self.mount = ids.MountId.invalid();
        self.first_loc = .none;
        self.second_loc = .none;
        self.expected_epoch = 0;
        self.observed_epoch = 0;
        self.property = 0;
        self.message_len = 0;
    }

    pub fn message(self: *const Diagnostic) []const u8 {
        return self.message_buf[0..self.message_len];
    }

    pub fn setMessage(self: *Diagnostic, comptime fmt: []const u8, args: anytype) void {
        const out = std.fmt.bufPrint(&self.message_buf, fmt, args) catch {
            const fb = "ui diagnostic truncated";
            @memcpy(self.message_buf[0..fb.len], fb);
            self.message_len = fb.len;
            return;
        };
        self.message_len = out.len;
    }

    pub fn recordDuplicateKey(
        self: *Diagnostic,
        parent: ids.MountId,
        key: ids.Key,
        first_loc: source_loc.SourceLoc,
        second_loc: source_loc.SourceLoc,
    ) void {
        self.clear();
        self.kind = .duplicate_key;
        self.parent = parent;
        self.first_loc = first_loc;
        self.second_loc = second_loc;
        var kbuf: [64]u8 = undefined;
        var b1: [96]u8 = undefined;
        var b2: [96]u8 = undefined;
        self.setMessage(
            "duplicate sibling key {s} under parent #{d} ({s} and {s})",
            .{ source_loc.formatKey(key, &kbuf), parent.slot, first_loc.formatBuf(&b1), second_loc.formatBuf(&b2) },
        );
    }

    pub fn recordEscapedBuilder(self: *Diagnostic, expected: u64, observed: u64) void {
        self.clear();
        self.kind = .escaped_builder;
        self.expected_epoch = expected;
        self.observed_epoch = observed;
        self.setMessage(
            "escaped View builder: expected epoch {d}, observed {d}",
            .{ expected, observed },
        );
    }

    pub fn recordUnnamedActionable(self: *Diagnostic, mount: ids.MountId, key: ids.Key) void {
        self.clear();
        self.kind = .unnamed_actionable;
        self.mount = mount;
        var kbuf: [64]u8 = undefined;
        self.setMessage(
            "actionable control {s} (mount #{d}) has no visible label or accessible name",
            .{ source_loc.formatKey(key, &kbuf), mount.slot },
        );
    }

    pub fn recordTokenCycle(self: *Diagnostic, token: ids.StyleTokenId) void {
        self.clear();
        self.kind = .token_cycle;
        self.property = token;
        self.setMessage("style token cycle detected involving token #{d}", .{token});
    }
};

/// One line saying what went wrong, for the head of a report.
pub fn title(kind: DiagnosticKind) []const u8 {
    return switch (kind) {
        .none => "the build failed",
        .duplicate_key => "two siblings have the same key",
        .escaped_builder => "a View was used after its build ended",
        .write_during_build => "a cell was written while the view was being built",
        .unnamed_actionable => "a control has no name",
        .token_cycle => "theme tokens refer to each other in a cycle",
        .layout_track_disallowed => "an animation track is bound to a layout property",
        .stale_destination => "an action was sent to something that is gone",
        .stale_mount => "a handle refers to a node that is gone",
        .kind_mismatch => "a node changed kind under the same key",
    };
}

/// How to fix it (spec 39's table of mistakes).
pub fn remedy(kind: DiagnosticKind) []const u8 {
    return switch (kind) {
        .none => "",
        .duplicate_key => "key each item by a persistent id: `zer0.Key.item(item.id)`",
        .escaped_builder => "keep a model handle instead of the View; build only inside view()",
        .write_during_build => "send an action, or derive the value with a Memo",
        .unnamed_actionable => "give it a visible label or an accessible_name",
        .token_cycle => "make one of the tokens a literal value",
        .layout_track_disallowed => "animate a transform instead, or opt in to live layout",
        .stale_destination => "usually harmless; check that work owned by the closed part was cancelled",
        .stale_mount => "look the node up again by key instead of keeping its id",
        .kind_mismatch => "give the new kind of node its own key",
    };
}

/// A report for a person: what went wrong, under which parent, where it
/// was declared, and how to fix it. `path` is the parent's key path
/// (`MountTree.formatPath`), empty when unknown.
pub fn render(d: *const Diagnostic, err: anyerror, path: []const u8, buf: []u8) []const u8 {
    var w = std.Io.Writer.fixed(buf);
    renderTo(d, err, path, &w) catch {};
    return w.buffered();
}

fn renderTo(d: *const Diagnostic, err: anyerror, path: []const u8, w: *std.Io.Writer) !void {
    try w.print("zer0: {s} ({s})\n", .{ title(d.kind), @errorName(err) });
    if (path.len > 0) try w.print("  under:  {s}\n", .{path});
    var b: [160]u8 = undefined;
    if (d.first_loc.isSet()) try w.print("  first:  {s}\n", .{d.first_loc.formatBuf(&b)});
    if (d.second_loc.isSet()) try w.print("  again:  {s}\n", .{d.second_loc.formatBuf(&b)});
    if (d.message_len > 0) try w.print("  detail: {s}\n", .{d.message()});
    if (d.kind == .escaped_builder) try w.print("  epochs: expected {d}, observed {d}\n", .{ d.expected_epoch, d.observed_epoch });
    const fix = remedy(d.kind);
    if (fix.len > 0) try w.print("  fix:    {s}\n", .{fix});
}

test "a diagnostic renders as a report with the parent path and a remedy" {
    var d: Diagnostic = .{};
    d.recordDuplicateKey(ids.MountId.init(3, 1), ids.Key.name("row"), .{ .file = "inbox.zig", .line = 12, .column = 8 }, .{ .file = "inbox.zig", .line = 29, .column = 8 });
    var buf: [512]u8 = undefined;
    const text = render(&d, error.DuplicateKey, ".root/.list", &buf);
    try std.testing.expect(std.mem.indexOf(u8, text, "two siblings have the same key") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "under:  .root/.list") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "again:  inbox.zig:29:8") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "zer0.Key.item") != null);
}

test "diagnostics capture duplicate sibling keys with both source locations" {
    var d: Diagnostic = .{};
    const l1: source_loc.SourceLoc = .{ .file = "inbox.zig", .line = 12, .column = 8 };
    const l2: source_loc.SourceLoc = .{ .file = "inbox.zig", .line = 29, .column = 8 };
    d.recordDuplicateKey(ids.MountId.init(3, 1), ids.Key.name("row"), l1, l2);
    try std.testing.expectEqual(DiagnosticKind.duplicate_key, d.kind);
    try std.testing.expect(std.mem.indexOf(u8, d.message(), "inbox.zig:12:8") != null);
    try std.testing.expect(std.mem.indexOf(u8, d.message(), "inbox.zig:29:8") != null);

    d.recordEscapedBuilder(4, 3);
    try std.testing.expectEqual(DiagnosticKind.escaped_builder, d.kind);
    try std.testing.expect(std.mem.indexOf(u8, d.message(), "expected epoch 4") != null);
}
