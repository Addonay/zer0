//! Recovering from a lost GPU device (spec 02, PLAN I.29). A driver reset,
//! a GPU unplugged or a hung submission leaves every GPU object invalid; the
//! `gpu` package then reports the device lost, fails creation and skips
//! commands. The window host notices, has the runtime drop its GPU objects
//! (`releaseGpu`), recreates the native device and swapchain, and hands the
//! new device over (`adoptGpu`): pipelines, the glyph atlas and the textures
//! the runtime owns are built again from what the CPU kept. The app, its
//! state, the mount tree, focus, scroll and text fields are untouched.
//!
//! Custom materials are compiled again. Textures an app registered itself
//! (`registerTexture`, external resolvers) belong to the old device. They are dropped, and the
//! app's `pub fn onDeviceReset(self: *App) !void` hook runs after the new
//! device is in place so it can upload them again.
const std = @import("std");
const gpu = @import("gpu");

/// True when the runtime's device reports itself lost.
pub fn isLost(rt: anytype) bool {
    return rt.dev.status() == .lost;
}

/// Destroy every GPU object the runtime holds, while the old device still
/// exists. CPU copies (glyph atlases, owned texture pixels) are kept.
pub fn releaseGpu(rt: anytype) void {
    rt.discardCandidate();
    rt.renderer.releaseGpu();
    rt.text.releaseGpu();
    rt.uploads.releaseGpu(rt.dev);
    var it = rt.owned_textures.valueIterator();
    while (it.next()) |tex| tex.releaseGpu(rt.dev);
    // App-registered bindings point at the old device; owned ones are
    // rebound in `adoptGpu`.
    rt.user_textures.clearRetainingCapacity();
    rt.external_textures = null;
}

/// Build everything again on `dev` after `releaseGpu`, then let the app
/// upload what it owns and paint the whole window.
pub fn adoptGpu(rt: anytype, dev: *gpu.Device) !void {
    rt.dev = dev;
    try rt.renderer.adoptGpu(dev);
    try rt.text.adoptGpu(dev);
    try rt.materials.adoptGpu(&rt.renderer);
    var it = rt.owned_textures.iterator();
    while (it.next()) |e| {
        try rt.uploadOwnedTexture(e.value_ptr);
        try rt.user_textures.put(rt.allocator, e.key_ptr.*, .{ .view = e.value_ptr.view, .sampler = rt.renderer.sampler_linear });
    }
    rt.stats.device_resets += 1;
    rt.needs_paint = true;
    const App = @TypeOf(rt.app);
    if (@hasDecl(App, "onDeviceReset")) try rt.app.onDeviceReset();
}

test "a lost device is replaced and the app keeps its state, textures and glyphs" {
    const reactive = @import("../reactive/root.zig");
    const ui = @import("../ui/root.zig");
    const core = @import("../core/root.zig");
    const runtime_mod = @import("runtime.zig");
    const App = struct {
        pub const Action = union(enum) { inc };
        count: reactive.Cell(i64),
        resets: u32 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{ .count = try reactive.Cell(i64).create(graph, 41) };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var col = try v.column(.root, .{ .padding = .all(8), .gap = 8 });
            try col.number(.value, self.count, .{});
            try col.button(.inc, .{ .label = "More", .activate = .inc });
        }

        pub fn onAction(self: *@This(), _: Action) !void {
            try self.count.set(try self.count.get() + 1);
        }

        pub fn onDeviceReset(self: *@This()) !void {
            self.resets += 1;
        }
    };
    const a = std.testing.allocator;
    const opts: gpu.Options = .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } };
    var first = try gpu.Device.init(a, opts);
    var first_alive = true;
    defer if (first_alive) first.deinit();
    const rt = try runtime_mod.UiRuntime(App).create(a, std.testing.io, &first, 1, core.geometry.Size.init(200, 120));
    var second: gpu.Device = undefined;
    var second_alive = false;
    defer {
        rt.destroy();
        if (second_alive) second.deinit();
    }
    const sig: @import("../renderer/root.zig").gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    _ = try rt.prepareFrame(core.time.Instant.fromNs(0), 0.016, 1, sig, 200, 120, .black_opaque);
    rt.promoteCandidate();
    try rt.createRgbaTexture(7, 2, 1, &.{ 255, 0, 0, 255, 0, 255, 0, 255 });
    const glyphs = rt.text.glyph_lookup.count();
    const foil: @import("materials.zig").MaterialDesc = .{ .fragment = &@import("../renderer/root.zig").shaders.ui_material_foil_frag, .uniform_size = @sizeOf(@import("../renderer/abi.zig").FoilParams), .texture_count = 2 };
    const material = try rt.registerMaterial(foil);

    first.notifyLost(-4);
    try std.testing.expect(isLost(rt));
    releaseGpu(rt);
    try std.testing.expectEqual(gpu.Image.invalid, rt.owned_textures.get(7).?.image);
    first.deinit();
    first_alive = false;
    second = try gpu.Device.init(a, opts);
    second_alive = true;
    try adoptGpu(rt, &second);

    try std.testing.expect(!isLost(rt));
    try std.testing.expectEqual(@as(u64, 1), rt.stats.device_resets);
    try std.testing.expectEqual(@as(u32, 1), rt.app.resets);
    // Materials were compiled again and are still hooked up.
    try std.testing.expect(rt.renderer.custom_materials != null);
    const shader = rt.materials.get(@backingInt(material)).?.shader;
    try std.testing.expectEqual(gpu.ResourceState.valid, second.state(shader));
    const tex = rt.owned_textures.get(7).?;
    try std.testing.expect(tex.image != .invalid and tex.view != .invalid);
    try std.testing.expectEqual(tex.view, rt.user_textures.get(7).?.view);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255, 0, 255, 0, 255 }, tex.pixels);
    // Glyphs stay cached and the whole atlas waits to be uploaded again.
    try std.testing.expectEqual(glyphs, rt.text.glyph_lookup.count());
    try std.testing.expect(rt.text.atlas.dirty_regions.items.len == 1);
    const uploads = rt.text.atlas_uploads;
    rt.uploadTextures();
    try std.testing.expect(rt.text.atlas_uploads > uploads);

    // The app still works and paints on the new device.
    const before = try rt.app.count.peek(rt.graph);
    const m = (try rt.resolveMountByKey(.inc)).?;
    _ = try rt.dispatchAction(m, .activate);
    _ = try rt.prepareFrame(core.time.Instant.fromNs(16_000_000), 0.016, 1, sig, 200, 120, .black_opaque);
    rt.promoteCandidate();
    try std.testing.expectEqual(before + 1, try rt.app.count.peek(rt.graph));
    try std.testing.expect(rt.renderer.vbuf != .invalid);
}
