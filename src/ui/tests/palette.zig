//! Full behavioral conformance script from spec/50-behavior.md:
//! open via keyboard -> IME partial Japanese phrase commit once -> move
//! highlight twice -> switch theme -> ignore late stale search result ->
//! execute once -> return focus to surviving source control -> verify
//! minimal semantic diff.
const std = @import("std");
const ids = @import("../ids.zig");
const palette = @import("../command_palette.zig");
const semantics = @import("../semantics.zig");
const focus_mod = @import("../focus.zig");
const overlay_mod = @import("../overlay.zig");
const tree_mod = @import("../tree.zig");
const reactive = @import("../../reactive/root.zig");
const hot_node = @import("../hot_node.zig");
const core = @import("../../core/root.zig");

test "command palette conformance script from spec 50" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const source_btn = try tree.allocMount(.button, ids.Key.name("open_palette"), .none);
    const dialog_m = try tree.allocMount(.dialog, ids.Key.name("commands"), .none);
    const input_m = try tree.allocMount(.input, ids.Key.name("query"), .none);
    tree.resolve(source_btn).?.flags |= hot_node.HotNode.flag_focusable;
    tree.resolve(input_m).?.flags |= hot_node.HotNode.flag_focusable;
    try tree.appendChild(tree.root_id, source_btn);
    try tree.appendChild(tree.root_id, dialog_m);
    try tree.appendChild(dialog_m, input_m);

    var fm = focus_mod.FocusManager.init(std.testing.allocator);
    defer fm.deinit();
    try std.testing.expect(fm.setFocus(&tree, source_btn));

    var overlays = overlay_mod.OverlayStack.init(std.testing.allocator);
    defer overlays.deinit();

    var pm = palette.PaletteMachine.init(std.testing.allocator, .{ .wrap = false, .skip_disabled = true });
    defer pm.deinit();

    // 1. Open using keyboard only.
    const open_eff = try pm.handle(.{ .open = fm.current() });
    try std.testing.expectEqual(palette.Effect.focus_input, open_eff);
    const fscope = try fm.pushScope(&tree, dialog_m, input_m, input_m, true);
    const ov = try overlays.push(
        dialog_m,
        core.geometry.Rect.init(100, 80, 480, 320),
        .{ .escape = true, .outside_click = true },
        fscope,
        ids.OverlayId.invalid(),
    );
    try std.testing.expect(fm.current().eql(input_m));

    // 2. Partial IME Japanese phrase: Enter confirms candidate, does NOT execute command.
    _ = try pm.handle(.{ .set_composing = true });
    _ = try pm.handle(.{ .type_query = .{ .query = "ひらく", .revision = 1 } });
    try std.testing.expectEqual(palette.Effect.none, try pm.handle(.enter));
    _ = try pm.handle(.{ .set_composing = false });

    const matches = [_]palette.OptionItem{
        .{ .id = 10, .label = "Open Project" },
        .{ .id = 20, .label = "Open File" },
        .{ .id = 30, .label = "Open Settings" },
    };
    _ = try pm.handle(.{ .refresh_options = .{ .request_id = 2, .items = &matches } });

    // 3. Move highlight twice (10 -> 20 -> 30).
    try std.testing.expectEqual(@as(u64, 20), (try pm.handle(.move_down)).reveal_option);
    try std.testing.expectEqual(@as(u64, 30), (try pm.handle(.move_down)).reveal_option);

    // 4. Switch theme: highlight survives!
    _ = try pm.handle(.theme_changed);
    try std.testing.expectEqual(@as(?u64, 30), pm.active_id);

    // 5. Late stale search result (request_id 1 < 2) ignored.
    _ = try pm.handle(.{ .refresh_options = .{ .request_id = 1, .items = matches[0..1] } });
    try std.testing.expectEqual(@as(u32, 3), pm.activeOrdinal().total);
    try std.testing.expectEqual(@as(u32, 3), pm.activeOrdinal().pos);

    // 6. Verify minimal semantic diff on highlight movement (no full option replacement).
    const before_sem = [_]semantics.SemanticNode{
        .{ .mount = input_m, .role = .combobox, .active_descendant = ids.MountId.init(100, 1) },
        .{ .mount = ids.MountId.init(100, 1), .role = .option, .flags = .{ .selected = true } },
        .{ .mount = ids.MountId.init(101, 1), .role = .option, .flags = .{ .selected = false } },
    };
    const after_sem = [_]semantics.SemanticNode{
        .{ .mount = input_m, .role = .combobox, .active_descendant = ids.MountId.init(101, 1) },
        .{ .mount = ids.MountId.init(100, 1), .role = .option, .flags = .{ .selected = false } },
        .{ .mount = ids.MountId.init(101, 1), .role = .option, .flags = .{ .selected = true } },
    };
    const sem_diff = try semantics.diffSnapshots(std.testing.allocator, &before_sem, &after_sem);
    defer std.testing.allocator.free(sem_diff);
    try std.testing.expectEqual(@as(usize, 3), sem_diff.len);

    // 7. Enter executes exactly one command (30).
    try std.testing.expectEqual(@as(u64, 30), (try pm.handle(.enter)).execute_command);
    try std.testing.expectEqual(@as(u64, 1), pm.executed_count);

    // 8. Close overlay and verify focus returns to surviving source button.
    _ = overlays.close(ov);
    fm.popScope(&tree, fscope);
    try std.testing.expect(fm.current().eql(source_btn));
}
