//! Pure-Zig SPIR-V reflection extracting entry points, descriptor sets/bindings,
//! input/output locations, built-ins, uniform block presence, and `GLSL.std.450`
//! imports straight from binary SPIR-V words.
const std = @import("std");
const spec = @import("spec.zig");
const types = @import("types.zig");

fn readString(words: []const u32, allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (words) |w| {
        for (0..4) |bi| {
            const ch: u8 = @truncate(w >> @intCast(bi * 8));
            if (ch == 0) return out.toOwnedSlice(allocator);
            try out.append(allocator, ch);
        }
    }
    return out.toOwnedSlice(allocator);
}

const DecorationState = struct {
    set: ?u32 = null,
    binding: ?u32 = null,
    location: ?u32 = null,
    built_in: ?spec.BuiltIn = null,
};

pub fn reflect(allocator: std.mem.Allocator, words: []const u32) !types.ModuleReflection {
    if (words.len < 5 or words[0] != spec.magic_number) return error.InvalidSpirv;
    var mod = types.ModuleReflection.init(allocator);
    errdefer mod.deinit();
    mod.version = words[1];
    mod.bound = words[3];

    var decs = std.AutoHashMapUnmanaged(u32, DecorationState).empty;
    defer decs.deinit(allocator);

    var i: usize = 5;
    while (i < words.len) {
        const hw = words[i];
        const wc = spec.decodeWordCount(hw);
        if (wc == 0 or i + wc > words.len) break;
        const op: spec.Op = @enumFromInt(spec.decodeOpcode(hw));
        const inst = words[i .. i + wc];

        switch (op) {
            .ext_inst_import => {
                if (wc >= 3) {
                    const name = try readString(inst[2..], allocator);
                    defer allocator.free(name);
                    if (std.mem.eql(u8, name, "GLSL.std.450")) mod.uses_glsl_std450 = true;
                }
            },
            .entry_point => {
                if (wc >= 4) {
                    const model: spec.ExecutionModel = @enumFromInt(inst[1]);
                    const fid = inst[2];
                    const name = try readString(inst[3..], allocator);
                    try mod.entries.append(allocator, .{ .model = model, .func_id = fid, .name = name });
                }
            },
            .decorate => {
                if (wc >= 4) {
                    const target = inst[1];
                    const dec: spec.Decoration = @enumFromInt(inst[2]);
                    const gop = try decs.getOrPutValue(allocator, target, .{});
                    switch (dec) {
                        .descriptor_set => gop.value_ptr.set = inst[3],
                        .binding => gop.value_ptr.binding = inst[3],
                        .location => gop.value_ptr.location = inst[3],
                        .built_in => gop.value_ptr.built_in = @enumFromInt(inst[3]),
                        else => {},
                    }
                }
            },
            .variable => {
                if (wc >= 4) {
                    const vid = inst[2];
                    const storage: spec.StorageClass = @enumFromInt(inst[3]);
                    if (storage != .function and storage != .private) {
                        const d = decs.get(vid) orelse DecorationState{};
                        try mod.bindings.append(allocator, .{
                            .var_id = vid,
                            .set = d.set orelse 0,
                            .binding = d.binding orelse 0,
                            .storage_class = storage,
                            .location = d.location,
                            .built_in = d.built_in,
                        });
                    }
                }
            },
            else => {},
        }
        i += wc;
    }
    return mod;
}

test "reflect extracts entry point and bindings from real card.frag.spv" {
    const frag_bytes align(4) = @embedFile("../renderer/card.frag.spv").*;
    const frag_words = std.mem.bytesAsSlice(u32, &frag_bytes);
    var info = try reflect(std.testing.allocator, frag_words);
    defer info.deinit();

    try std.testing.expectEqual(@as(usize, 1), info.entries.items.len);
    try std.testing.expectEqualStrings("main", info.entries.items[0].name);
    try std.testing.expectEqual(spec.ExecutionModel.fragment, info.entries.items[0].model);
    try std.testing.expect(info.uses_glsl_std450);
    try std.testing.expect(info.findBinding(0, 0) != null);
}
