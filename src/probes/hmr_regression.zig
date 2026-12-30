//! End-to-end live dynamic `.so` Hot Module Reload regression suite (`zig build test-hmr`).
//!
//! Loads four real compiled shared libraries (`v1` -> `v2` same-schema -> `v3`
//! schema-migrated with new Cell/Action/Memo -> `v4` failing view rollback)
//! inside a live `UiRuntime(HmrHostApp)` and verifies:
//! - UI copy, action logic, and reactive `Memo` formulas hot-swap cleanly.
//! - Matching `Cell`s, POD fields, and custom `saveHmrState`/`loadHmrState` survive.
//! - Host UI state (`MountId`s, `TextField` text, `ScrollController` offset) survives.
//! - Transactional rollback restores the previous live guest + shows error overlay.
//! - Zero memory leaks under `DebugAllocator`.
const std = @import("std");
const zer0 = @import("zer0");
const gpu = @import("gpu");

const dummy_sig: zer0.renderer.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn renderFrame(rt: *zer0.app.UiRuntime(zer0.hmr.HmrHostApp), t_ns: i64) !void {
    _ = try rt.prepareFrame(
        zer0.core.time.Instant.fromNs(t_ns),
        0.016,
        1.0,
        dummy_sig,
        480,
        360,
        zer0.scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
}

fn readLabel(rt: *const zer0.app.UiRuntime(zer0.hmr.HmrHostApp), key: anytype) ![]const u8 {
    const m = (try rt.resolveMountByKey(key)) orelse return error.MissingMount;
    const np = rt.host.tree.getPropsConst(m) orelse return error.MissingProps;
    return rt.host.tree.texts.get(np.label_text) orelse return error.MissingLabel;
}

fn readNumber(rt: *const zer0.app.UiRuntime(zer0.hmr.HmrHostApp), key: anytype) !i64 {
    const m = (try rt.resolveMountByKey(key)) orelse return error.MissingMount;
    const np = rt.host.tree.getPropsConst(m) orelse return error.MissingProps;
    for (np.items.items) |prop| {
        if (prop.tag == .number_value and prop.value == .int_val) return prop.value.int_val;
    }
    return error.MissingNumber;
}

fn clickButton(rt: *zer0.app.UiRuntime(zer0.hmr.HmrHostApp), key: anytype) !void {
    const m = (try rt.resolveMountByKey(key)) orelse return error.MissingMount;
    const rect = rt.host.layout.worldRectOf(&rt.host.tree, m) orelse return error.StaleMount;
    const cx = rect.origin.x + rect.size.width * 0.5;
    const cy = rect.origin.y + rect.size.height * 0.5;
    const pt = zer0.Point.init(cx, cy);
    try rt.handlePointer(.{ .kind = .down, .position = pt, .button = zer0.ui.input_router.PointerButton.left });
    try rt.handlePointer(.{ .kind = .up, .position = pt, .button = zer0.ui.input_router.PointerButton.left });
}

fn expectEq(comptime T: type, expected: T, actual: T) !void {
    if (expected != actual) {
        std.debug.print("FAIL: expected {any}, got {any}\n", .{ expected, actual });
        return error.AssertionFailed;
    }
}

fn expectStr(expected: []const u8, actual: []const u8) !void {
    if (!std.mem.eql(u8, expected, actual)) {
        std.debug.print("FAIL: expected \"{s}\", got \"{s}\"\n", .{ expected, actual });
        return error.AssertionFailed;
    }
}

pub fn main(init: std.process.Init) !void {
    var gpa_impl: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (gpa_impl.deinit() == .leak) {
            std.debug.print("FAIL: memory leak detected in hmr_regression!\n", .{});
            std.process.exit(1);
        }
    }
    const alloc = gpa_impl.allocator();

    var args = init.minimal.args.iterate();
    _ = args.next();
    const first_arg = args.next() orelse return error.MissingV1Path;
    if (std.mem.eql(u8, first_arg, "--dump-vulkan")) {
        const so_path = args.next() orelse return error.MissingSoPath;
        const out_dir = args.next() orelse return error.MissingOutDir;
        try dumpVulkanOverlayPreviews(alloc, init.io, so_path, out_dir);
        return;
    }
    const v1_path = first_arg;
    const v2_path = args.next() orelse return error.MissingV2Path;
    const v3_path = args.next() orelse return error.MissingV3Path;
    const v4_path = args.next() orelse return error.MissingV4Path;
    const v5_path = args.next() orelse return error.MissingV5Path;

    var dev = try gpu.Device.init(alloc, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try zer0.app.UiRuntime(zer0.hmr.HmrHostApp).createWith(
        alloc,
        init.io,
        &dev,
        1,
        zer0.Size.init(480, 360),
        zer0.hmr.host.InitCtx{
            .io = init.io,
            .config = zer0.hmr.HostConfig{
                .lib_path = v1_path,
                .show_overlay = true,
                .verbose = false,
            },
        },
    );
    defer rt.destroy();

    // ---- Phase 1: v1 initial state, interaction, TextField editing, and scrolling ----
    try renderFrame(rt, 0);
    try expectStr("v1-banner", try readLabel(rt, .banner));
    try expectEq(i64, 5, try readNumber(rt, .count_readout));
    try expectEq(i64, 10, try readNumber(rt, .derived_readout));
    try expectStr("init-v1", try readLabel(rt, .note_label));

    // Click Inc (+1) -> count = 6, derived = 12
    try clickButton(rt, .inc_btn);
    try renderFrame(rt, 16_000_000);
    try expectEq(i64, 6, try readNumber(rt, .count_readout));
    try expectEq(i64, 12, try readNumber(rt, .derived_readout));

    // Focus TextField & type live edits (updates host FieldRegistry + custom_note!)
    try clickButton(rt, .editor);
    for (" + live") |ch| try rt.handleChar(ch);
    try renderFrame(rt, 32_000_000);
    try expectStr("seed + live", (try rt.fieldTextOf(.editor)).?);

    // Scroll `.scroller` down to y = 64.0
    const scroller_m1 = (try rt.resolveMountByKey(.scroller)).?;
    const editor_m1 = (try rt.resolveMountByKey(.editor)).?;
    const banner_m1 = (try rt.resolveMountByKey(.banner)).?;
    const inc_m1 = (try rt.resolveMountByKey(.inc_btn)).?;
    try rt.scroll.offsets.put(alloc, scroller_m1, 64.0);

    std.debug.print("PASS [1/5 v1_initial]: banner=v1-banner count=6 derived=12 field=\"seed + live\" scroll_y=64.0\n", .{});

    // ---- Phase 2: LIVE HOT RELOAD v1 -> v2 (same schema, new UI + Memo + Action logic) ----
    const ok2 = try rt.app.reloadFromPath(rt, v2_path);
    try expectEq(bool, true, ok2);
    try renderFrame(rt, 48_000_000);

    try expectEq(u64, 1, rt.app.stats.reloads_succeeded);
    try expectEq(bool, false, rt.app.stats.schema_changed);
    // Keyed MountIds survived 100% identically!
    try expectEq(bool, true, banner_m1.eql((try rt.resolveMountByKey(.banner)).?));
    try expectEq(bool, true, editor_m1.eql((try rt.resolveMountByKey(.editor)).?));
    try expectEq(bool, true, scroller_m1.eql((try rt.resolveMountByKey(.scroller)).?));
    try expectEq(bool, true, inc_m1.eql((try rt.resolveMountByKey(.inc_btn)).?));

    // Updated UI + preserved Cell + NEW Memo formula (6 * 3 = 18) + preserved TextField & scroll!
    try expectStr("v2-hot-reloaded", try readLabel(rt, .banner));
    try expectEq(i64, 6, try readNumber(rt, .count_readout));
    try expectEq(i64, 18, try readNumber(rt, .derived_readout));
    try expectStr("seed + live", try readLabel(rt, .note_label));
    try expectStr("seed + live", (try rt.fieldTextOf(.editor)).?);
    const scroll_after_v2 = rt.scroll.offsets.get(scroller_m1).?;
    if (@abs(scroll_after_v2 - 64.0) > 0.01) return error.ScrollLostOnV2;

    // Click Inc -> runs v2's NEW `+10` handler (6 -> 16, derived 16 * 3 = 48)!
    try clickButton(rt, .inc_btn);
    try renderFrame(rt, 64_000_000);
    try expectEq(i64, 16, try readNumber(rt, .count_readout));
    try expectEq(i64, 48, try readNumber(rt, .derived_readout));

    std.debug.print("PASS [2/5 v2_same_schema_swap]: swap={d}us fields={d} count=16 derived=48 scroll_y={d:.1}\n", .{
        rt.app.stats.last_swap_us,
        rt.app.stats.last_fields_restored,
        scroll_after_v2,
    });

    // ---- Phase 3: LIVE HOT RELOAD v2 -> v3 (SCHEMA MIGRATION: reordered/removed/added Cell + Action + Memo) ----
    const ok3 = try rt.app.reloadFromPath(rt, v3_path);
    try expectEq(bool, true, ok3);
    try renderFrame(rt, 80_000_000);

    try expectEq(u64, 2, rt.app.stats.reloads_succeeded);
    try expectEq(bool, true, rt.app.stats.schema_changed);
    try expectStr("v3-schema-migrated", try readLabel(rt, .banner));
    try expectEq(i64, 16, try readNumber(rt, .count_readout));
    try expectEq(i64, 100, try readNumber(rt, .bonus_readout));
    // NEW v3 Memo formula: count * 10 + bonus = 16 * 10 + 100 = 260!
    try expectEq(i64, 260, try readNumber(rt, .derived_readout));
    try expectStr("seed + live", try readLabel(rt, .note_label));
    try expectStr("seed + live", (try rt.fieldTextOf(.editor)).?);
    const scroll_after_v3 = rt.scroll.offsets.get(scroller_m1).?;
    if (@abs(scroll_after_v3 - 64.0) > 0.01) return error.ScrollLostOnV3;

    // Click brand-new `.bonus_btn` (v3 Action.add_bonus = 25 -> bonus = 125, derived = 285)!
    try clickButton(rt, .bonus_btn);
    try renderFrame(rt, 96_000_000);
    try expectEq(i64, 125, try readNumber(rt, .bonus_readout));
    try expectEq(i64, 285, try readNumber(rt, .derived_readout));

    std.debug.print("PASS [3/5 v3_schema_migration]: swap={d}us fields={d} count=16 bonus=125 derived=285\n", .{
        rt.app.stats.last_swap_us,
        rt.app.stats.last_fields_restored,
    });

    // ---- Phase 4: TRANSACTIONAL ROLLBACK on failing v4 + bad path ----
    const ok4 = try rt.app.reloadFromPath(rt, v4_path);
    try expectEq(bool, false, ok4);
    try renderFrame(rt, 112_000_000);

    try expectEq(u64, 1, rt.app.stats.rollbacks);
    try expectEq(u64, 1, rt.app.stats.reloads_failed);
    if (!rt.app.hasErrors()) return error.MissingErrorOverlayText;
    // Sculpted Next.js-style error overlay + bottom-left issue pill mounted live alongside rolled-back v3 UI!
    if ((try rt.resolveMountByKey(.hmr_error_overlay)) == null) return error.MissingErrorOverlayMount;
    if ((try rt.resolveMountByKey(.hmr_issue_pill)) == null) return error.MissingIssuePillMount;
    // All v3 state survived rollback untouched!
    try expectStr("v3-schema-migrated", try readLabel(rt, .banner));
    try expectEq(i64, 16, try readNumber(rt, .count_readout));
    try expectEq(i64, 125, try readNumber(rt, .bonus_readout));
    try expectEq(i64, 285, try readNumber(rt, .derived_readout));
    try expectStr("seed + live", (try rt.fieldTextOf(.editor)).?);

    // Pressing Escape collapses the dialog down to the bottom-left Issue Pill (Next.js behavior)!
    try rt.handleKey(.{ .code = .escape, .down = true });
    try renderFrame(rt, 128_000_000);
    try expectEq(bool, true, rt.app.hasErrors());
    try expectEq(bool, false, rt.app.hasOpenOverlay());
    if ((try rt.resolveMountByKey(.hmr_error_overlay)) != null) return error.ErrorOverlayDidNotCollapse;
    if ((try rt.resolveMountByKey(.hmr_issue_pill)) == null) return error.IssuePillLostOnCollapse;

    // Clicking the bottom-left Issue Pill re-expands the sculpted Error Overlay!
    try clickButton(rt, .hmr_issue_pill);
    try renderFrame(rt, 144_000_000);
    try expectEq(bool, true, rt.app.hasOpenOverlay());
    if ((try rt.resolveMountByKey(.hmr_error_overlay)) == null) return error.ErrorOverlayDidNotReexpand;

    // Missing `.so` path fails cleanly without disturbing v3!
    const ok_missing = try rt.app.reloadFromPath(rt, "/tmp/nonexistent_zer0_guest.so");
    try expectEq(bool, false, ok_missing);
    try expectEq(u64, 2, rt.app.stats.reloads_failed);
    try expectStr("v3-schema-migrated", try readLabel(rt, .banner));

    std.debug.print("PASS [4/5 v4_rollback_and_overlay]: rollbacks={d} failed={d} sculpted_overlay_toggle=ok\n", .{
        rt.app.stats.rollbacks,
        rt.app.stats.reloads_failed,
    });
    // ---- Phase 5: app hooks in a hot-reloaded guest: onStart gets a working Ui, onOsEvent hears events ----
    const ok5 = try rt.app.reloadFromPath(rt, v5_path);
    try expectEq(bool, true, ok5);
    try renderFrame(rt, 160_000_000);
    try renderFrame(rt, 176_000_000);
    try expectStr("v5-hooks", try readLabel(rt, .banner));
    try expectEq(i64, 1, try readNumber(rt, .starts_readout));
    // onStart's `send(.started)` went through the host's queue to the new guest (16 + 1000).
    try expectEq(i64, 1016, try readNumber(rt, .count_readout));
    // Its `after(30, .ticked)` timer fires once the clock passes it.
    try renderFrame(rt, 240_000_000);
    try renderFrame(rt, 256_000_000);
    try expectEq(i64, 1, try readNumber(rt, .ticks_readout));
    try rt.app.onOsEvent(.{ .data = .{ .moved = .{ .x = 42, .y = 7 } } });
    try renderFrame(rt, 272_000_000);
    try expectEq(i64, 42, try readNumber(rt, .moved_readout));
    std.debug.print("PASS [5/5 v5_app_hooks]: starts=1 count=1016 ticks=1 moved_x=42\n", .{});

    std.debug.print("ALL HMR REGRESSION CHECKS PASSED (0 leaks)\n", .{});
}

fn writePpm(allocator: std.mem.Allocator, path: []const u8, w: u32, h: u32, rgba: []const u8) !void {
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);
    const fd = std.c.open(path_z.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, @as(std.c.mode_t, 0o644));
    if (fd < 0) return error.OpenFailed;
    defer _ = std.c.close(fd);

    var hdr_buf: [64]u8 = undefined;
    const hdr = try std.fmt.bufPrint(&hdr_buf, "P6\n{d} {d}\n255\n", .{ w, h });
    _ = std.c.write(fd, hdr.ptr, hdr.len);

    const rgb = try allocator.alloc(u8, @as(usize, w) * @as(usize, h) * 3);
    defer allocator.free(rgb);
    const px_count = @as(usize, w) * @as(usize, h);
    for (0..px_count) |i| {
        rgb[i * 3 + 0] = rgba[i * 4 + 0];
        rgb[i * 3 + 1] = rgba[i * 4 + 1];
        rgb[i * 3 + 2] = rgba[i * 4 + 2];
    }
    var off: usize = 0;
    while (off < rgb.len) {
        const n = std.c.write(fd, rgb.ptr + off, rgb.len - off);
        if (n <= 0) return error.WriteFailed;
        off += @intCast(n);
    }
}

fn dumpVulkanOverlayPreviews(
    alloc: std.mem.Allocator,
    io: std.Io,
    so_path: []const u8,
    out_dir: []const u8,
) !void {
    const W: u32 = 1086;
    const H: u32 = 840;
    const vk = gpu.vulkan;
    var ctx = try vk.Context.init(.headless, .any);
    defer ctx.deinit();

    var dev = try gpu.Device.init(alloc, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = .srgb8a8, .depth_format = .depth },
    });
    defer dev.deinit();
    defer ctx.wait_idle();

    const sig: zer0.renderer.gpu_renderer.TargetSignature = .{
        .color_format = .srgb8a8,
        .depth_format = .depth,
        .sample_count = 1,
    };
    var target = try zer0.renderer.gpu_renderer.OffscreenTarget.init(&dev, W, H, sig);
    defer target.deinit();

    const rt = try zer0.app.UiRuntime(zer0.hmr.HmrHostApp).createWith(
        alloc,
        io,
        &dev,
        1,
        zer0.Size.init(@floatFromInt(W), @floatFromInt(H)),
        zer0.hmr.host.InitCtx{
            .io = io,
            .config = zer0.hmr.HostConfig{
                .lib_path = so_path,
                .show_overlay = true,
                .verbose = false,
            },
        },
    );
    defer rt.destroy();

    const sample_err =
        "examples/counter.zig:115:27: error: use of undeclared identifier 'undefined_step_value'\n" ++
        "            .increment => cur + undefined_step_value,\n" ++
        "                          ^~~~~~~~~~~~~~~~~~~~~~~~~~\n" ++
        "examples/counter.zig:112:12: note: inside function 'CounterApp.onAction'\n" ++
        "    pub fn onAction(self: *CounterApp, action: Action) !void {\n" ++
        "           ^~~~~~~~\n" ++
        "referenced by:\n" ++
        "    CounterApp.onAction: examples/counter.zig:112:12\n" ++
        "    HmrHostApp.onAction: src/hmr/host.zig:688:42\n" ++
        "    std.start.callMain: /usr/lib/zig/lib/std/start.zig:512:5\n" ++
        "    14 reference(s) hidden; use '-freference-trace=16' to see all references\n" ++
        "examples/counter.zig:119:53: error: expected type 'i64', found '[]const u8'\n" ++
        "        try self.count.set(next);\n" ++
        "                                                    ^~~~\n";

    rt.app.overlay.setBuildError(sample_err);
    rt.app.overlay.dark_mode = false;
    rt.app.overlay_dirty = true;

    const clear_col = zer0.scene.color_space.LinearPremul.fromSrgb(0.06, 0.08, 0.14, 1.0);
    const pixels = try alloc.alloc(u8, @as(usize, W) * @as(usize, H) * 4);
    defer alloc.free(pixels);

    const names = [_][]const u8{ "zer0_error_light.ppm", "zer0_error_dark.ppm", "zer0_error_minimized.ppm" };
    for (names, 0..) |fname, idx| {
        if (idx == 1) {
            rt.app.overlay.dark_mode = true;
            rt.app.overlay_dirty = true;
        } else if (idx == 2) {
            rt.app.overlay.dark_mode = false;
            rt.app.overlay.expanded = false;
            rt.app.overlay_dirty = true;
        }
        try rt.renderOffscreen(
            zer0.core.time.Instant.fromNs(@intCast((idx + 1) * 16_000_000)),
            0.016,
            1.0,
            &target,
            clear_col,
        );
        ctx.wait_idle();
        try dev.readImage(target.color_img, .{}, pixels, .{});
        const full = try std.fmt.allocPrint(alloc, "{s}/{s}", .{ out_dir, fname });
        defer alloc.free(full);
        try writePpm(alloc, full, W, H, pixels);
        std.debug.print("Wrote {s}\n", .{full});
    }
}
