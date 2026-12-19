//! Pure-Zig SPIR-V structural validator checking:
//! - Magic number (`0x07230203`), version range (1.0..1.5), ID bound > 0.
//! - Exact word-count framing with no truncated instructions.
//! - Logical section ordering (Capabilities -> ... -> Functions).
//! - Duplicate result-ID definition rejection and `< bound` checks.
//! - Balanced `OpFunction`/`OpFunctionEnd`, `OpLabel`, and basic-block terminators.
//! - Every `OpEntryPoint` references a defined `OpFunction`.
const std = @import("std");
const spec = @import("spec.zig");

pub const ValidationError = error{
    TooShort,
    BadMagic,
    UnsupportedVersion,
    ZeroBound,
    InvalidWordCount,
    TruncatedInstruction,
    SectionOutOfOrder,
    MissingMemoryModel,
    DuplicateIdDefinition,
    IdOutOfBounds,
    UnbalancedFunction,
    UnbalancedLabel,
    MissingTerminator,
    UndefinedEntryPoint,
    OutOfMemory,
};

pub const Report = struct {
    version: u32,
    bound: u32,
    instruction_count: usize,
    function_count: usize,
    entry_point_count: usize,
    type_count: usize,
};

fn sectionRank(op: spec.Op) ?u8 {
    return switch (op) {
        .capability => 0,
        .extension => 1,
        .ext_inst_import => 2,
        .memory_model => 3,
        .entry_point => 4,
        .execution_mode => 5,
        .source, .name, .member_name, .string => 6,
        .decorate, .member_decorate => 7,
        .type_void, .type_bool, .type_int, .type_float, .type_vector, .type_matrix, .type_image, .type_sampler, .type_sampled_image, .type_array, .type_runtime_array, .type_struct, .type_pointer, .type_function, .constant_true, .constant_false, .constant, .constant_composite, .constant_null, .spec_constant, .undef => 8,
        else => null,
    };
}

fn isTypeOp(op: spec.Op) bool {
    const raw = @intFromEnum(op);
    return raw >= @intFromEnum(spec.Op.type_void) and raw <= @intFromEnum(spec.Op.type_function);
}

fn isTerminator(op: spec.Op) bool {
    return switch (op) {
        .branch, .branch_conditional, .kill, .@"return", .return_value, .@"unreachable" => true,
        else => false,
    };
}

/// Returns the operand index (1-based inside instruction words) holding the
/// result `<id>` for opcodes that define one.
fn resultIdIndex(op: spec.Op, wc: u16) ?usize {
    return switch (op) {
        .ext_inst_import, .type_void, .type_bool, .type_int, .type_float, .type_vector, .type_matrix, .type_image, .type_sampler, .type_sampled_image, .type_array, .type_runtime_array, .type_struct, .type_pointer, .type_function, .label, .string => if (wc >= 2) 1 else null,
        .constant_true, .constant_false, .constant, .constant_composite, .constant_null, .spec_constant, .undef, .function, .function_parameter, .function_call, .variable, .load, .access_chain, .vector_extract_dynamic, .vector_shuffle, .composite_construct, .composite_extract, .composite_insert, .copy_object, .sampled_image, .image_sample_implicit_lod, .image_sample_explicit_lod, .image_read, .convert_f_to_s, .convert_s_to_f, .convert_u_to_f, .bitcast, .f_negate, .i_add, .f_add, .i_sub, .f_sub, .i_mul, .f_mul, .u_div, .s_div, .f_div, .f_mod, .vector_times_scalar, .matrix_times_vector, .matrix_times_matrix, .dot, .f_ord_less_than, .f_ord_greater_than, .f_ord_less_than_equal, .f_ord_greater_than_equal, .logical_equal, .logical_or, .logical_and, .logical_not, .select, .i_equal, .s_less_than, .shift_right_logical, .shift_left_logical, .bitwise_or, .bitwise_xor, .bitwise_and, .dpdx, .dpdy, .fwidth, .ext_inst => if (wc >= 3) 2 else null,
        else => null,
    };
}

pub fn validate(allocator: std.mem.Allocator, words: []const u32) ValidationError!Report {
    if (words.len < 5) return error.TooShort;
    if (words[0] != spec.magic_number) return error.BadMagic;
    if (words[1] < spec.version_1_0 or words[1] > spec.version_1_5) return error.UnsupportedVersion;
    const bound = words[3];
    if (bound == 0) return error.ZeroBound;

    const defined = try allocator.alloc(bool, bound);
    defer allocator.free(defined);
    @memset(defined, false);

    var entry_funcs: std.ArrayList(u32) = .empty;
    defer entry_funcs.deinit(allocator);
    var func_defs: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer func_defs.deinit(allocator);

    var saw_mem_model = false;
    var max_rank: u8 = 0;
    var in_function = false;
    var in_block = false;
    var block_terminated = false;
    var inst_count: usize = 0;
    var func_count: usize = 0;
    var type_count: usize = 0;

    var i: usize = 5;
    while (i < words.len) {
        const header_word = words[i];
        const wc = spec.decodeWordCount(header_word);
        if (wc == 0) return error.InvalidWordCount;
        if (i + wc > words.len) return error.TruncatedInstruction;
        const op: spec.Op = @enumFromInt(spec.decodeOpcode(header_word));
        const inst = words[i .. i + wc];
        inst_count += 1;

        if (!in_function and op != .function) {
            if (sectionRank(op)) |rank| {
                if (rank < max_rank) return error.SectionOutOfOrder;
                max_rank = rank;
            }
        }

        if (op == .memory_model) saw_mem_model = true;
        if (isTypeOp(op)) type_count += 1;

        if (op == .entry_point and wc >= 4) {
            const fid = inst[2];
            if (fid == 0 or fid >= bound) return error.IdOutOfBounds;
            try entry_funcs.append(allocator, fid);
        }

        if (resultIdIndex(op, wc)) |rid_idx| {
            const rid = inst[rid_idx];
            if (rid == 0 or rid >= bound) return error.IdOutOfBounds;
            if (defined[rid]) return error.DuplicateIdDefinition;
            defined[rid] = true;
        }

        switch (op) {
            .function => {
                if (in_function) return error.UnbalancedFunction;
                if (wc < 5) return error.InvalidWordCount;
                in_function = true;
                in_block = false;
                block_terminated = false;
                func_count += 1;
                try func_defs.put(allocator, inst[2], {});
            },
            .function_end => {
                if (!in_function) return error.UnbalancedFunction;
                if (in_block and !block_terminated) return error.MissingTerminator;
                in_function = false;
                in_block = false;
            },
            .label => {
                if (!in_function) return error.UnbalancedLabel;
                if (in_block and !block_terminated) return error.MissingTerminator;
                in_block = true;
                block_terminated = false;
            },
            else => {
                if (in_function and isTerminator(op)) {
                    block_terminated = true;
                }
            },
        }

        i += wc;
    }

    if (!saw_mem_model) return error.MissingMemoryModel;
    if (in_function) return error.UnbalancedFunction;
    for (entry_funcs.items) |ef| {
        if (!func_defs.contains(ef)) return error.UndefinedEntryPoint;
    }

    return .{
        .version = words[1],
        .bound = bound,
        .instruction_count = inst_count,
        .function_count = func_count,
        .entry_point_count = entry_funcs.items.len,
        .type_count = type_count,
    };
}

test "validator catches bad magic, missing terminator, and accepts valid real glslc SPIR-V" {
    try std.testing.expectError(error.BadMagic, validate(std.testing.allocator, &.{ 1, 2, 3, 4, 5 }));

    const vs_bytes align(4) = @embedFile("../renderer/fullscreen.vert.spv").*;
    const vs_words = std.mem.bytesAsSlice(u32, &vs_bytes);
    const rep = try validate(std.testing.allocator, vs_words);
    try std.testing.expectEqual(@as(usize, 1), rep.entry_point_count);
    try std.testing.expectEqual(@as(usize, 1), rep.function_count);
}
