//! Custom shader materials for `View.material`: the app hands over a fragment
//! shader written for the UI quad (see `ui_material_foil_frag` in
//! `renderer/shaders/ui.zig` for the contract), the runtime compiles it for
//! its device, and nodes that show it draw their box through it with their
//! own uniform bytes and textures.
const std = @import("std");
const gpu = @import("gpu");
const ui = @import("../ui/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const abi = @import("../renderer/abi.zig");

pub const MaterialId = ui.view.MaterialId;
pub const max_textures = ui.view.max_material_textures;
/// Largest uniform block a material may declare.
pub const max_uniform_bytes = 16 * 1024;
/// Ids `UiRuntime.registerMaterial` hands out; `Application` uses the ones below.
pub const window_ids_start: u16 = 0x4000;

pub const MaterialDesc = struct {
    /// SPIR-V of the fragment stage, entry point `main`. Uniform block 2
    /// (set 0, binding 2) is the material's own; texture `i` is at set 1,
    /// image binding `2i`, sampler binding `2i + 1`. Must stay valid while
    /// windows may still compile it, so `@embedFile` it.
    fragment: []align(4) const u8,
    /// Size of uniform block 2, 0 for none. Nodes pass exactly this many bytes.
    uniform_size: u32 = 0,
    /// Textures it samples, at most `max_textures`.
    texture_count: u8 = 0,
    label: [:0]const u8 = "zer0_material",
};

pub const Entry = struct {
    shader: gpu.Shader,
    uniform_size: u32,
    texture_count: u8,
    /// Kept to compile the shader again after the device was lost.
    desc: MaterialDesc,
};

pub const MaterialTable = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMapUnmanaged(u16, Entry) = .empty,
    next_local: u16 = window_ids_start,

    pub fn init(allocator: std.mem.Allocator) MaterialTable {
        return .{ .allocator = allocator };
    }

    /// The shaders belong to the renderer's pipeline cache, which frees them.
    pub fn deinit(self: *MaterialTable) void {
        self.entries.deinit(self.allocator);
    }

    pub fn get(self: *const MaterialTable, id: u16) ?Entry {
        return self.entries.get(id);
    }

    /// Compile `desc` as material `id`, replacing what was there.
    pub fn put(self: *MaterialTable, renderer: *renderer_mod.GpuRenderer, id: u16, desc: MaterialDesc) !void {
        if (desc.texture_count > max_textures) return error.TooManyMaterialTextures;
        if (desc.uniform_size > max_uniform_bytes or desc.uniform_size % 16 != 0) return error.InvalidMaterialUniforms;
        try self.entries.ensureUnusedCapacity(self.allocator, 1);
        const shader = try compile(renderer, desc);
        if (self.entries.fetchRemove(id)) |old| renderer.cache.evictShader(renderer.dev, old.value.shader);
        self.entries.putAssumeCapacity(id, .{ .shader = shader, .uniform_size = desc.uniform_size, .texture_count = desc.texture_count, .desc = desc });
    }

    /// Compile every material again after the renderer moved to a new
    /// device; the old shaders went with the old one.
    pub fn adoptGpu(self: *MaterialTable, renderer: *renderer_mod.GpuRenderer) !void {
        var it = self.entries.valueIterator();
        while (it.next()) |e| e.shader = try compile(renderer, e.desc);
    }

    fn compile(renderer: *renderer_mod.GpuRenderer, desc: MaterialDesc) !gpu.Shader {
        var ubos: [3]gpu.ShaderUniformBlock = .{
            .{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms), .bindings = .{ .spirv = 0 } },
            .{ .slot = 1, .stage = .fragment, .size = @sizeOf(abi.ClipUniforms), .bindings = .{ .spirv = 1 } },
            .{ .slot = 2, .stage = .fragment, .size = desc.uniform_size, .bindings = .{ .spirv = 2 } },
        };
        var views: [max_textures]gpu.ShaderView = undefined;
        var samplers: [max_textures]gpu.ShaderSampler = undefined;
        var pairs: [max_textures]gpu.TextureSamplerPair = undefined;
        for (0..desc.texture_count) |i| {
            views[i] = .{ .slot = @intCast(i), .stage = .fragment, .kind = .{ .texture = .{ .image_type = .@"2d", .sample_type = .float } }, .bindings = .{ .spirv = @intCast(2 * i) } };
            samplers[i] = .{ .slot = @intCast(i), .stage = .fragment, .type = .filtering, .bindings = .{ .spirv = @intCast(2 * i + 1) } };
            pairs[i] = .{ .stage = .fragment, .view = @intCast(i), .sampler = @intCast(i) };
        }
        const n = desc.texture_count;
        return renderer.cache.createSpirvShader(renderer.dev, renderer.vs_ui_quad, desc.fragment, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = renderer.vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = desc.fragment } },
            } },
            .uniform_blocks = ubos[0..if (desc.uniform_size > 0) 3 else 2],
            .views = views[0..n],
            .samplers = samplers[0..n],
            .texture_sampler_pairs = pairs[0..n],
            .label = desc.label,
        });
    }

    /// Compile `desc` under a fresh window-local id.
    pub fn add(self: *MaterialTable, renderer: *renderer_mod.GpuRenderer, desc: MaterialDesc) !MaterialId {
        if (self.next_local == std.math.maxInt(u16)) return error.TooManyMaterials;
        const id = self.next_local;
        try self.put(renderer, id, desc);
        self.next_local += 1;
        return @fromBackingInt(id);
    }

    pub fn remove(self: *MaterialTable, renderer: *renderer_mod.GpuRenderer, id: u16) void {
        if (self.entries.fetchRemove(id)) |old| renderer.cache.evictShader(renderer.dev, old.value.shader);
    }
};

/// What a material texture slot shows.
pub const TextureRef = union(enum) {
    none,
    texture: u32,
    cached: u64,
};

/// A live material node's id, uniform bytes (owned) and textures.
pub const Binding = struct {
    id: u16,
    uniforms: []u8,
    textures: [max_textures]TextureRef = @splat(.none),
};

test "a material compiles for the UI quad, is replaced in place and removed" {
    const a = std.testing.allocator;
    var dev = try gpu.Device.init(a, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
    defer dev.deinit();
    var r = try renderer_mod.GpuRenderer.init(a, &dev, 64);
    defer r.deinit();
    var table = MaterialTable.init(a);
    defer table.deinit();
    const foil: MaterialDesc = .{ .fragment = &renderer_mod.shaders.ui_material_foil_frag, .uniform_size = @sizeOf(abi.FoilParams), .texture_count = 2 };
    const id = try table.add(&r, foil);
    try std.testing.expectEqual(window_ids_start, @backingInt(id));
    const first = table.get(@backingInt(id)).?.shader;
    try table.put(&r, @backingInt(id), foil);
    try std.testing.expect(table.get(@backingInt(id)).?.shader != first);
    try std.testing.expectError(error.TooManyMaterialTextures, table.add(&r, .{ .fragment = foil.fragment, .texture_count = 5 }));
    try std.testing.expectError(error.InvalidMaterialUniforms, table.add(&r, .{ .fragment = foil.fragment, .uniform_size = 20 }));
    const bad = [_]u32{ 0x07230203, 0, 0, 0, 0 };
    try std.testing.expect(std.meta.isError(table.add(&r, .{ .fragment = std.mem.sliceAsBytes(&bad) })));
    table.remove(&r, @backingInt(id));
    try std.testing.expect(table.get(@backingInt(id)) == null);
}
