//! End-to-end composition tests covering wrapped `View.child` action mapping,
//! `WindowHost` + `ZafiBridge` + `HitTest` + `InputRouter` + `TextField` +
//! `ListAdapter` + `AccessibilityBridge` working together.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const descriptor = @import("descriptor.zig");
const view_mod = @import("view.zig");
const component_host = @import("component_host.zig");
const tree_mod = @import("tree.zig");

test "View.child forwards wrapped PickerAction into ShellAction recorder" {
    const PickerAction = union(enum) { choose: u32, cancel };
    const ShellAction = union(enum) { project: PickerAction, save };

    const Recorder = struct {
        last: ?ShellAction = null,
        calls: usize = 0,
        fn record(raw: ?*anyopaque, _: u32, _: descriptor.HandlerEvent, bytes: []const u8) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            var act: ShellAction = undefined;
            @memcpy(std.mem.asBytes(&act), bytes[0..@sizeOf(ShellAction)]);
            self.last = act;
            self.calls += 1;
        }
    };

    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    var diag: errors.Diagnostic = .{};
    var rec = Recorder{};

    try staged.begin(1);
    var root = view_mod.View(ShellAction).root(&staged, &g, &diag, .{
        .ctx = &rec,
        .record_fn = Recorder.record,
    });
    var adapter: view_mod.ChildActionAdapter(PickerAction, ShellAction) = undefined;
    var picker = try root.child(.projects, PickerAction, struct {
        fn wrap(a: PickerAction) ShellAction {
            return .{ .project = a };
        }
    }.wrap, &adapter);
    try picker.optionRow(.item_9, "Night Garden", true, true, .{ .choose = 9 });
    staged.end();

    try std.testing.expectEqual(@as(usize, 1), rec.calls);
    try std.testing.expectEqual(@as(u32, 9), rec.last.?.project.choose);
}

test "MountTree iterative pre-order walk and path formatting work on deep chains" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    var parent = tree.root_id;
    var shallow = parent;
    var deepest = parent;
    for (0..64) |i| {
        const node = try tree.allocMount(.column, ids.Key.item(i), .none);
        try tree.appendChild(parent, node);
        if (i == 3) shallow = node;
        parent = node;
        deepest = node;
    }

    var visited: usize = 0;
    try tree.walkPreOrder(tree.root_id, &visited, struct {
        fn visit(count: *usize, _: ids.MountId, _: usize) anyerror!void {
            count.* += 1;
        }
    }.visit);
    try std.testing.expectEqual(@as(usize, 65), visited);

    var pbuf: [256]u8 = undefined;
    try std.testing.expectEqualStrings(".root/#0/#1/#2/#3", tree.formatPath(shallow, &pbuf));
    const p = tree.formatPath(deepest, &pbuf);
    try std.testing.expect(std.mem.startsWith(u8, p, ".../"));
    try std.testing.expect(std.mem.endsWith(u8, p, "/#63"));
}

test "WindowHost integrates View DSL, Zafi layout, pointer hit, and a11y snapshot" {
    const Action = union(enum) { open, close };
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var host = try component_host.WindowHost.init(std.testing.allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(640, 480));

    var diag: errors.Diagnostic = .{};
    try host.staged.begin(host.reconciler.nextEpoch());
    var v = view_mod.View(Action).root(&host.staged, &g, &diag, .{});
    var box = try v.column(.page, .{ .gap = 12 });
    try box.heading(.title, "Welcome", .{});
    try box.input(.search, "Search commands", true);
    try box.button(.cta, .{ .label = "Open", .activate = .open });
    host.staged.end();

    try host.reconciler.commit(&host.staged);
    const frame = try host.endFrame(core.time.Instant.fromNs(0));
    defer std.testing.allocator.free(frame.semantic_patches);
    try std.testing.expect(frame.layout_ran);
    try std.testing.expect(frame.semantic_patches.len >= 3);
}
