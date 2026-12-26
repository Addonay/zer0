//! Unit tests for `zer0.hmr`: ABI-safe `TypeId` fingerprinting, `StateBag`
//! automatic comptime capture/restore + schema migration, live SPIR-V shader
//! hot reload (`PipelineCache` + `GpuRenderer`), and Linux `inotify` watcher.
const std = @import("std");
const builtin = @import("builtin");
const reactive = @import("../reactive/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const hmr = @import("../hmr/root.zig");

test "hmr TypeId fingerprints distinguish types, layouts, and phantom handles without rodata pointers" {
    const t_i64 = reactive.ids.TypeId.of(i64);
    const t_u64 = reactive.ids.TypeId.of(u64);
    const t_cell = reactive.ids.TypeId.of(reactive.ids.CellId);
    const t_memo = reactive.ids.TypeId.of(reactive.ids.MemoId);
    const S1 = struct { a: i32, b: f32 };
    const S2 = struct { b: f32, a: i32 };

    try std.testing.expect(t_i64.eql(reactive.ids.TypeId.of(i64)));
    try std.testing.expect(!t_i64.eql(t_u64));
    try std.testing.expect(!t_cell.eql(t_memo));
    try std.testing.expect(!reactive.ids.TypeId.of(S1).eql(reactive.ids.TypeId.of(S2)));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(reactive.ids.TypeId));
}

test "hmr StateBag automatically migrates matching Cells, POD fields, and custom hooks across schema changes" {
    const AppV1 = struct {
        graph: *reactive.Graph,
        count: reactive.Cell(i64),
        ratio: reactive.Cell(f32),
        removed_cell: reactive.Cell(bool),
        step: i32 = 1,
        type_changed: i32 = 42,
        custom_val: u64 = 0,

        pub fn saveHmrState(self: *const @This(), w: *hmr.StateWriter) !void {
            try w.putValue("custom_val", u64, self.custom_val);
            try w.putBytes("tag", "alpha");
        }
    };

    const AppV2 = struct {
        // Reordered fields, removed `removed_cell`, changed `type_changed` from i32 -> f64,
        // and added brand-new `bonus` Cell!
        step: i32 = 99,
        type_changed: f64 = 3.14,
        bonus: reactive.Cell(i64),
        ratio: reactive.Cell(f32),
        count: reactive.Cell(i64),
        graph: *reactive.Graph,
        custom_val: u64 = 0,
        restored_tag: [16]u8 = @splat(0),
        restored_tag_len: usize = 0,

        pub fn loadHmrState(self: *@This(), r: *const hmr.StateReader) !void {
            if (r.getValue("custom_val", u64)) |v| self.custom_val = v;
            if (r.getBytes("tag")) |b| {
                const n = @min(b.len, self.restored_tag.len);
                @memcpy(self.restored_tag[0..n], b[0..n]);
                self.restored_tag_len = n;
            }
        }
    };

    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();

    var bag = hmr.StateBag.init(std.testing.allocator);
    defer bag.deinit();

    const v1: AppV1 = .{
        .graph = &g,
        .count = try reactive.Cell(i64).create(&g, 77),
        .ratio = try reactive.Cell(f32).create(&g, 0.75),
        .removed_cell = try reactive.Cell(bool).create(&g, true),
        .step = 7,
        .type_changed = 999,
        .custom_val = 0xdeadbeef,
    };

    try hmr.state.captureAppState(AppV1, &v1, &g, &bag);
    g.resetForHmr();
    g.verifyInvariants();

    var v2: AppV2 = .{
        .graph = &g,
        .count = try reactive.Cell(i64).create(&g, 0),
        .ratio = try reactive.Cell(f32).create(&g, 0.0),
        .bonus = try reactive.Cell(i64).create(&g, 500),
    };

    const restored = try hmr.state.restoreAppState(AppV2, &v2, &g, &bag);
    // `count`, `ratio`, `step`, and `custom_val` matched by name + type -> 4 auto-restored fields.
    try std.testing.expectEqual(@as(usize, 4), restored);
    try std.testing.expectEqual(@as(i64, 77), try v2.count.peek(&g));
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), try v2.ratio.peek(&g), 1e-6);
    try std.testing.expectEqual(@as(i64, 500), try v2.bonus.peek(&g)); // new field keeps default
    try std.testing.expectEqual(@as(i32, 7), v2.step);
    try std.testing.expectApproxEqAbs(@as(f64, 3.14), v2.type_changed, 1e-6); // type mismatch safely skipped
    try std.testing.expectEqual(@as(u64, 0xdeadbeef), v2.custom_val);
    try std.testing.expectEqualStrings("alpha", v2.restored_tag[0..v2.restored_tag_len]);
    try std.testing.expect(hmr.state.appSchemaHash(AppV1) != hmr.state.appSchemaHash(AppV2));
}

test "hmr SPIR-V shader hot reload validates bytecode, evicts stale pipelines, and rejects corrupt SPIR-V cleanly" {
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    var r = try renderer_mod.GpuRenderer.init(std.testing.allocator, &dev, 4096);
    defer r.deinit();

    const sig: renderer_mod.gpu_renderer.TargetSignature = .{
        .color_format = .rgba8,
        .depth_format = .depth,
        .sample_count = 1,
    };

    // Populate cached pipelines for `.solid` and `.shape`.
    const old_solid = r.sh_solid;
    const old_shape = r.sh_shape;
    _ = try r.cache.getOrCreatePipeline(&dev, old_solid, sig, .source_over, .ui_quad);
    _ = try r.cache.getOrCreatePipeline(&dev, old_shape, sig, .source_over, .ui_quad);
    try std.testing.expectEqual(@as(usize, 2), r.cache.pipelines.count());

    // 1. Corrupt SPIR-V is rejected WITHOUT touching the live `.solid` shader or pipelines!
    var garbage align(4) = [_]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19 };
    try std.testing.expectError(error.BadMagic, r.reloadUiShader(.solid, null, &garbage));
    try std.testing.expectEqual(old_solid, r.sh_solid);
    try std.testing.expectEqual(@as(usize, 2), r.cache.pipelines.count());
    try std.testing.expectEqual(@as(u64, 0), r.cache.reloads);

    // 2. Valid SPIR-V replaces `.solid`, evicts ONLY `.solid`'s pipeline, and leaves `.shape`'s cached!
    try r.reloadUiShader(.solid, null, &renderer_mod.shaders.ui_solid_frag);
    try std.testing.expect(r.sh_solid != old_solid);
    try std.testing.expectEqual(old_shape, r.sh_shape);
    try std.testing.expectEqual(@as(u64, 1), r.cache.reloads);
    try std.testing.expectEqual(@as(u64, 1), r.cache.evicted_pipelines);
    try std.testing.expectEqual(@as(usize, 1), r.cache.pipelines.count());

    // 3. Filename mapping matches AOT shader artifact names cleanly.
    try std.testing.expectEqual(renderer_mod.gpu_renderer.UiShaderSlot.solid, renderer_mod.gpu_renderer.UiShaderSlot.fromFilename("zer0-ui_solid_frag.spv").?);
    try std.testing.expectEqual(renderer_mod.gpu_renderer.UiShaderSlot.blur, renderer_mod.gpu_renderer.UiShaderSlot.fromFilename("ui_blur_frag.spv").?);
    try std.testing.expect(renderer_mod.gpu_renderer.UiShaderSlot.fromFilename("unrelated.spv") == null);
}

test "hmr Linux inotify FileWatcher detects atomic file write with debounce and zero leaks" {
    if (builtin.os.tag != .linux) return;

    const pid: u32 = @intCast(std.os.linux.getpid());
    const dir_path = try std.fmt.allocPrintSentinel(std.testing.allocator, "/tmp/zer0_hmr_watch_test_{d}", .{pid}, 0);
    defer std.testing.allocator.free(dir_path);
    const file_z = try std.fmt.allocPrintSentinel(std.testing.allocator, "{s}/sample.zig", .{dir_path}, 0);
    defer std.testing.allocator.free(file_z);

    _ = std.c.mkdir(dir_path.ptr, 0o755);
    defer {
        _ = std.c.unlink(file_z.ptr);
        _ = std.c.rmdir(dir_path.ptr);
    }

    var watcher = try hmr.FileWatcher.init(std.testing.allocator, 10);
    defer watcher.deinit();
    try watcher.addExtension(".zig");
    try watcher.watchDir(dir_path);
    try std.testing.expect(watcher.fd() != null);

    // Write a matching `.zig` file inside the watched dir.
    const fd = std.c.open(file_z.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, @as(std.c.mode_t, 0o644));
    try std.testing.expect(fd >= 0);
    _ = std.c.write(fd, "const x = 1;\n", 13);
    _ = std.c.close(fd);

    // First poll at t=1_000_000 captures the inotify event and starts the 10ms debounce window.
    const r1 = watcher.poll(1_000_000);
    try std.testing.expect(!r1.triggered);
    try std.testing.expect(watcher.hasPendingDebounce());

    // Second poll after debounce window fires exactly once with the filename.
    const r2 = watcher.poll(20_000_000);
    try std.testing.expect(r2.triggered);
    try std.testing.expectEqualStrings("sample.zig", r2.last_name);
    try std.testing.expect(!watcher.hasPendingDebounce());
}

test "hmr diagnostics parses multi-error Zig stderr, disk code frames, caret spans, notes, and ignore-listed frames" {
    const pid: u32 = @intCast(std.os.linux.getpid());
    const tmp_src = try std.fmt.allocPrintSentinel(std.testing.allocator, "/tmp/zer0_hmr_diag_{d}.zig", .{pid}, 0);
    defer std.testing.allocator.free(tmp_src);
    defer _ = std.c.unlink(tmp_src.ptr);

    const src_body =
        \\const std = @import("std");
        \\
        \\pub fn onAction(x: i32) i32 {
        \\    const total = x + missing_symbol;
        \\    return total;
        \\}
        \\
    ;
    const fd = std.c.open(tmp_src.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, @as(std.c.mode_t, 0o644));
    try std.testing.expect(fd >= 0);
    _ = std.c.write(fd, src_body.ptr, src_body.len);
    _ = std.c.close(fd);

    const sample_stderr = try std.fmt.allocPrint(
        std.testing.allocator,
        "\x1b[1m{s}:4:23: \x1b[31merror:\x1b[0m use of undeclared identifier 'missing_symbol'\n" ++
            "    const total = x + missing_symbol;\n" ++
            "                      ^~~~~~~~~~~~~~\n" ++
            "{s}:3:8: note: declared inside function here\n" ++
            "pub fn onAction(x: i32) i32 {{\n" ++
            "       ^~~~~~~~\n" ++
            "referenced by:\n" ++
            "    guest.dispatch: src/hmr/guest.zig:84:12\n" ++
            "    start.callMain: /usr/lib/zig/lib/std/start.zig:512:5\n" ++
            "    4 reference(s) hidden; use '-freference-trace=6' to see all references\n" ++
            "{s}:5:12: error: expected type 'u8', found 'i32'\n" ++
            "    return total;\n" ++
            "           ^~~~~\n",
        .{ tmp_src, tmp_src, tmp_src },
    );
    defer std.testing.allocator.free(sample_stderr);

    var list = hmr.DiagnosticList.init(std.testing.allocator);
    defer list.deinit();
    try list.parseZigStderr(sample_stderr, .build_error, "Zig 0.17.1");

    try std.testing.expectEqual(@as(usize, 2), list.count());
    const d0 = &list.items.items[0];
    try std.testing.expectEqual(hmr.DiagnosticKind.build_error, d0.kind);
    try std.testing.expectEqualStrings("use of undeclared identifier 'missing_symbol'", d0.message);
    try std.testing.expectEqual(@as(u32, 4), d0.line);
    try std.testing.expectEqual(@as(u32, 23), d0.col);
    try std.testing.expectEqual(@as(u32, 14), d0.caret_len);
    try std.testing.expectEqualStrings("onAction", d0.symbol);
    try std.testing.expect(d0.code_lines.items.len >= 4);
    try std.testing.expectEqual(@as(usize, 3), d0.notes.items.len);
    try std.testing.expectEqual(@as(u32, 4), d0.hidden_ref_count);
    // 1 stdlib note + 4 hidden refs = 5 ignore-listed frames!
    try std.testing.expectEqual(@as(usize, 5), d0.ignoredCount());
    try std.testing.expectEqual(@as(usize, 2), d0.visibleCount());

    const md = try d0.formatForClipboard(std.testing.allocator);
    defer std.testing.allocator.free(md);
    try std.testing.expect(std.mem.indexOf(u8, md, "Build Error (Zig 0.17.1)") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "missing_symbol") != null);
    try std.testing.expect(std.mem.indexOf(u8, md, "@ onAction") != null);

    const d1 = &list.items.items[1];
    try std.testing.expectEqualStrings("expected type 'u8', found 'i32'", d1.message);
    try std.testing.expectEqual(@as(u32, 5), d1.line);
    try std.testing.expectEqual(@as(u32, 12), d1.col);
    try std.testing.expectEqual(@as(u32, 5), d1.caret_len);
}

test "hmr ErrorOverlayState pagination, collapse-to-pill, theme toggle, copy, and keyboard navigation" {
    var ov = hmr.ErrorOverlayState.init(std.testing.allocator);
    defer ov.deinit();

    ov.setBuildError(
        "src/a.zig:10:5: error: first error\n" ++
            "    foo();\n" ++
            "    ^~~\n" ++
            "src/b.zig:20:9: error: second error\n" ++
            "    bar();\n" ++
            "    ^~~\n",
    );
    try std.testing.expectEqual(@as(usize, 2), ov.diagnostics.count());
    try std.testing.expect(ov.isExpanded());
    try std.testing.expectEqual(@as(usize, 0), ov.active_index);

    // ArrowRight & prev_error action paginate cleanly
    try std.testing.expect(ov.handleKey(.{ .code = .arrow_right, .down = true }));
    try std.testing.expectEqual(@as(usize, 1), ov.active_index);
    try std.testing.expect(ov.handleAction(hmr.error_overlay.makeAction(.prev_error), 100));
    try std.testing.expectEqual(@as(usize, 0), ov.active_index);

    // Copy queues Markdown clipboard text and sets feedback timer
    try std.testing.expect(ov.handleAction(hmr.error_overlay.makeAction(.copy_error), 1_000));
    try std.testing.expect(ov.copied_until_ns > 1_000);
    const clip = ov.takePendingClipboard().?;
    defer std.testing.allocator.free(clip);
    try std.testing.expect(std.mem.indexOf(u8, clip, "first error") != null);

    // Theme toggle flips light/dark and locks user override
    try std.testing.expect(!ov.dark_mode);
    try std.testing.expect(ov.handleAction(hmr.error_overlay.makeAction(.toggle_theme), 2_000));
    try std.testing.expect(ov.dark_mode);
    ov.syncSystemTheme(false);
    try std.testing.expect(ov.dark_mode);

    // Escape collapses overlay while preserving diagnostics for the floating issue pill
    try std.testing.expect(ov.handleKey(.{ .code = .escape, .down = true }));
    try std.testing.expect(!ov.isExpanded());
    try std.testing.expect(ov.hasErrors());

    // Clicking the issue pill re-expands
    try std.testing.expect(ov.handleAction(hmr.error_overlay.makeAction(.toggle_expand), 3_000));
    try std.testing.expect(ov.isExpanded());
}
