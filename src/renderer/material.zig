//! Material manifest, artifact cache key, variant selector, fallback
//! resolution, and atomic hot-reload replacement keeping older pipelines alive
//! through their last completion serial (`spec/16-materials.md`, `spec/44-material-abi.md`).
const std = @import("std");
const utils = @import("../utils/root.zig");
const gpu = @import("../gpu/root.zig");

pub const Domain = enum(u8) {
    local_fill,
    isolated_layer,
    backdrop_filter,
    history_effect,
};

pub const Variant = enum(u8) {
    full,
    reduced,
    still,
};

pub const Manifest = struct {
    package: []const u8,
    version: u32,
    entry: []const u8,
    domain: Domain,
    uniform_size: u32,
    uniform_align: u32 = 16,
    texture_count: u8 = 0,
    fallback_package: ?[]const u8 = null,
    animated: bool = false,

    pub fn schemaHash(self: Manifest) u64 {
        var h = utils.hash.Hasher.init(utils.hash.default_seed);
        h.write(self.package);
        h.writeInt(self.version);
        h.write(self.entry);
        h.writeInt(@intFromEnum(self.domain));
        h.writeInt(self.uniform_size);
        h.writeInt(self.uniform_align);
        h.writeInt(self.texture_count);
        return h.final();
    }

    pub fn artifactKey(self: Manifest, variant: Variant, spirv_bytes: []const u8) u64 {
        var h = utils.hash.Hasher.init(self.schemaHash());
        h.writeInt(@intFromEnum(variant));
        h.write(spirv_bytes);
        return h.final();
    }
};

pub const RetiredPipeline = struct {
    pipeline: gpu.Pipeline,
    shader: gpu.Shader,
    last_serial: u64,
};

pub const MaterialSlot = struct {
    manifest: Manifest,
    active_shader: gpu.Shader = .invalid,
    active_pipeline: gpu.Pipeline = .invalid,
    schema_hash: u64,
    used_fallback: bool = false,
};

pub const MaterialRegistry = struct {
    allocator: std.mem.Allocator,
    slots: std.ArrayList(MaterialSlot) = .empty,
    retired: std.ArrayList(RetiredPipeline) = .empty,

    pub fn init(allocator: std.mem.Allocator) MaterialRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MaterialRegistry, dev: *gpu.Device) void {
        for (self.retired.items) |r| {
            if (r.pipeline != .invalid) dev.destroy(r.pipeline);
            if (r.shader != .invalid) dev.destroy(r.shader);
        }
        self.retired.deinit(self.allocator);
        for (self.slots.items) |s| {
            if (s.active_pipeline != .invalid) dev.destroy(s.active_pipeline);
            if (s.active_shader != .invalid) dev.destroy(s.active_shader);
        }
        self.slots.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn register(self: *MaterialRegistry, manifest: Manifest, shader: gpu.Shader, pipeline: gpu.Pipeline) !usize {
        const idx = self.slots.items.len;
        try self.slots.append(self.allocator, .{
            .manifest = manifest,
            .active_shader = shader,
            .active_pipeline = pipeline,
            .schema_hash = manifest.schemaHash(),
        });
        return idx;
    }

    /// Atomically replace a material's pipeline while keeping the prior pipeline
    /// alive until `completed_serial >= in_flight_serial` (`spec/44-material-abi.md`).
    pub fn hotReplace(
        self: *MaterialRegistry,
        slot_idx: usize,
        new_manifest: Manifest,
        new_shader: gpu.Shader,
        new_pipeline: gpu.Pipeline,
        in_flight_serial: u64,
    ) !void {
        const slot = &self.slots.items[slot_idx];
        if (slot.active_pipeline != .invalid or slot.active_shader != .invalid) {
            try self.retired.append(self.allocator, .{
                .pipeline = slot.active_pipeline,
                .shader = slot.active_shader,
                .last_serial = in_flight_serial,
            });
        }
        slot.manifest = new_manifest;
        slot.active_shader = new_shader;
        slot.active_pipeline = new_pipeline;
        slot.schema_hash = new_manifest.schemaHash();
    }

    pub fn collectRetired(self: *MaterialRegistry, dev: *gpu.Device, completed_serial: u64) usize {
        var freed: usize = 0;
        var i: usize = 0;
        while (i < self.retired.items.len) {
            const r = self.retired.items[i];
            if (r.last_serial <= completed_serial) {
                if (r.pipeline != .invalid) dev.destroy(r.pipeline);
                if (r.shader != .invalid) dev.destroy(r.shader);
                _ = self.retired.orderedRemove(i);
                freed += 1;
            } else {
                i += 1;
            }
        }
        return freed;
    }
};

test "material registry hashes schemas deterministically and defers retired pipeline destruction" {
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    var reg = MaterialRegistry.init(std.testing.allocator);
    defer reg.deinit(&dev);

    const m: Manifest = .{
        .package = "demo.foil",
        .version = 1,
        .entry = "foil_main",
        .domain = .isolated_layer,
        .uniform_size = 48,
        .texture_count = 2,
        .fallback_package = "demo.static_highlight",
    };
    try std.testing.expectEqual(m.schemaHash(), m.schemaHash());
    try std.testing.expect(m.artifactKey(.full, "a") != m.artifactKey(.reduced, "a"));

    const spirv = @import("../spirv/root.zig");
    const vs = try spirv.shaders.buildFullscreenVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try spirv.shaders.buildSolidColorFrag(std.testing.allocator);
    defer std.testing.allocator.free(fs);
    const sh = try dev.createShader(.{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs } },
            .fragment = .{ .code = .{ .bytecode = fs } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = 16 }},
    });
    const pipe = try dev.createPipeline(.{ .shader = sh, .depth = .{ .format = .none } });

    const slot = try reg.register(m, sh, pipe);
    try reg.hotReplace(slot, m, .invalid, .invalid, 5);
    try std.testing.expectEqual(@as(usize, 0), reg.collectRetired(&dev, 4));
    try std.testing.expectEqual(@as(usize, 1), reg.collectRetired(&dev, 5));
}
