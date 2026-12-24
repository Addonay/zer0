// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const HasherU32 = base.HasherU32;
const InitializeOptions = base.InitializeOptions;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const Status = base.Status;
const byteDistance = base.byteDistance;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const XXH_PRIME32_1 = 2654435761;
pub const XXH_PRIME32_2 = 2246822519;
pub const XXH_PRIME32_3 = 3266489917;
pub const XXH_PRIME32_4 = 668265263;
pub const XXH_PRIME32_5 = 374761393;
pub const INITIAL_V0 = 606290984;
pub const INITIAL_V1 = 2246822519;
pub const INITIAL_V2 = 0;
pub const INITIAL_V3 = 1640531535;

pub const Hasher = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        length_modulo_u32: u32 = 0,
        length_overflows_u32: bool = false,
        padding0: u8 = 0,
        padding1: u8 = 0,
        buf_len: u8 = 0,
        buf_data: [16]u8 = @splat(0),
        v0: u32 = 0,
        v1: u32 = 0,
        v2: u32 = 0,
        v3: u32 = 0,
    } = .{},

    pub fn init() Hasher {
        var self: Hasher = .{};
        _ = self.initialize(InitializeOptions.ALREADY_ZEROED);
        return self;
    }

    pub fn reset(self: *Hasher) void {
        _ = self.initialize(InitializeOptions.DEFAULT);
    }

    pub fn alloc(allocator: std.mem.Allocator) std.mem.Allocator.Error!*Hasher {
        const self = try allocator.create(Hasher);
        self.* = .{};
        _ = self.initialize(InitializeOptions.ALREADY_ZEROED);
        return self;
    }

    pub fn destroy(self: *Hasher, allocator: std.mem.Allocator) void {
        allocator.destroy(self);
    }

    pub inline fn hasherU32(self: *Hasher) HasherU32 {
        return HasherU32.from(self);
    }

    pub fn initialize(self: *Hasher, arg_options: u32) Status {
        var options = arg_options;
        if ((options & InitializeOptions.ALREADY_ZEROED) != 0) {
            if (self.state.magic != 0) {
                return Status.error_initialize_falsely_claimed_already_zeroed;
            }
        } else {
            if ((options & InitializeOptions.LEAVE_INTERNAL_BUFFERS_UNINITIALIZED) == 0) {
                self.* = .{};
                options |= InitializeOptions.ALREADY_ZEROED;
            } else {
                self.state = .{};
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    pub fn getQuirk(self: *const Hasher, key: u32) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.getQuirkU64(key);
    }

    pub fn setQuirk(self: *Hasher, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return self.setQuirkU64(key, value).ensureNotSuspension();
    }

    pub fn getQuirkU64(self: *const Hasher, key: u32) u64 {
        _ = key;
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Hasher, key: u32, value: u64) Status {
        _ = key;
        _ = value;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return Status.error_unsupported_option;
    }

    pub fn setQuirkBytes(self: *Hasher, key: u32, value: []const u8) Status {
        _ = key;
        _ = value;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return Status.error_unsupported_option;
    }

    pub fn update(self: *Hasher, arg_x: []const u8) void {
        var x: []const u8 = arg_x;
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        var remaining: []const u8 = &.{};
        if ((self.state.length_modulo_u32 == 0) and !self.state.length_overflows_u32) {
            self.state.v0 = 606290984;
            self.state.v1 = 2246822519;
            self.state.v2 = 0;
            self.state.v3 = 1640531535;
        }
        while (x.len > 0) {
            remaining = subsliceJ(x, 0);
            if (x.len > 16777216) {
                remaining = subsliceI(x, 16777216);
                x = subsliceJ(x, 16777216);
            }
            self.up(x);
            x = remaining;
        }
        return;
    }

    pub fn updateU32(self: *Hasher, x: []const u8) u32 {
        if (self.state.magic != MAGIC_OK) {
            return 0;
        }
        self.update(x);
        return self.checksumU32();
    }

    fn up(self: *Hasher, arg_x: []const u8) void {
        var x: []const u8 = arg_x;
        var new_lmu: u32 = 0;
        var buf_u32: u32 = 0;
        var buf_len: u32 = 0;
        var v0: u32 = 0;
        var v1: u32 = 0;
        var v2: u32 = 0;
        var v3: u32 = 0;
        var p: []const u8 = &.{};
        new_lmu = self.state.length_modulo_u32 +% (@as(u32, @truncate(x.len)));
        self.state.length_overflows_u32 = (new_lmu < self.state.length_modulo_u32) or self.state.length_overflows_u32;
        self.state.length_modulo_u32 = new_lmu;
        while (true) {
            if (@as(u32, self.state.buf_len) >= 16) {
                buf_u32 = (((@as(u32, self.state.buf_data[0])) | ((@as(u32, self.state.buf_data[1])) << 8)) | ((@as(u32, self.state.buf_data[2])) << 16)) | ((@as(u32, self.state.buf_data[3])) << 24);
                v0 = self.state.v0 +% (buf_u32 *% 2246822519);
                v0 = (v0 << 13) | (v0 >> 19);
                self.state.v0 = v0 *% 2654435761;
                buf_u32 = (((@as(u32, self.state.buf_data[4])) | ((@as(u32, self.state.buf_data[5])) << 8)) | ((@as(u32, self.state.buf_data[6])) << 16)) | ((@as(u32, self.state.buf_data[7])) << 24);
                v1 = self.state.v1 +% (buf_u32 *% 2246822519);
                v1 = (v1 << 13) | (v1 >> 19);
                self.state.v1 = v1 *% 2654435761;
                buf_u32 = (((@as(u32, self.state.buf_data[8])) | ((@as(u32, self.state.buf_data[9])) << 8)) | ((@as(u32, self.state.buf_data[10])) << 16)) | ((@as(u32, self.state.buf_data[11])) << 24);
                v2 = self.state.v2 +% (buf_u32 *% 2246822519);
                v2 = (v2 << 13) | (v2 >> 19);
                self.state.v2 = v2 *% 2654435761;
                buf_u32 = (((@as(u32, self.state.buf_data[12])) | ((@as(u32, self.state.buf_data[13])) << 8)) | ((@as(u32, self.state.buf_data[14])) << 16)) | ((@as(u32, self.state.buf_data[15])) << 24);
                v3 = self.state.v3 +% (buf_u32 *% 2246822519);
                v3 = (v3 << 13) | (v3 >> 19);
                self.state.v3 = v3 *% 2654435761;
                self.state.buf_len = 0;
                break;
            }
            if (x.len <= 0) {
                return;
            }
            self.state.buf_data[@intCast(self.state.buf_len)] = x.ptr[0];
            self.state.buf_len +%= 1;
            x = subsliceI(x, 1);
        }
        buf_len = @as(u32, @as(u8, @truncate(@as(u32, self.state.buf_len) & 15)));
        v0 = self.state.v0;
        v1 = self.state.v1;
        v2 = self.state.v2;
        v3 = self.state.v3;
        {
            const i_slice_p: []const u8 = x;
            p.ptr = i_slice_p.ptr;
            p.len = 16;
            const i_end0_p: [*]const u8 = p.ptr + (((i_slice_p.len -% byteDistance(p.ptr, i_slice_p.ptr)) / 16) *% 16);
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end0_p)) {
                buf_u32 = (((@as(u32, p.ptr[0])) | ((@as(u32, p.ptr[1])) << 8)) | ((@as(u32, p.ptr[2])) << 16)) | ((@as(u32, p.ptr[3])) << 24);
                v0 = v0 +% (buf_u32 *% 2246822519);
                v0 = (v0 << 13) | (v0 >> 19);
                v0 = v0 *% 2654435761;
                buf_u32 = (((@as(u32, p.ptr[4])) | ((@as(u32, p.ptr[5])) << 8)) | ((@as(u32, p.ptr[6])) << 16)) | ((@as(u32, p.ptr[7])) << 24);
                v1 = v1 +% (buf_u32 *% 2246822519);
                v1 = (v1 << 13) | (v1 >> 19);
                v1 = v1 *% 2654435761;
                buf_u32 = (((@as(u32, p.ptr[8])) | ((@as(u32, p.ptr[9])) << 8)) | ((@as(u32, p.ptr[10])) << 16)) | ((@as(u32, p.ptr[11])) << 24);
                v2 = v2 +% (buf_u32 *% 2246822519);
                v2 = (v2 << 13) | (v2 >> 19);
                v2 = v2 *% 2654435761;
                buf_u32 = (((@as(u32, p.ptr[12])) | ((@as(u32, p.ptr[13])) << 8)) | ((@as(u32, p.ptr[14])) << 16)) | ((@as(u32, p.ptr[15])) << 24);
                v3 = v3 +% (buf_u32 *% 2246822519);
                v3 = (v3 << 13) | (v3 >> 19);
                v3 = v3 *% 2654435761;
                p.ptr += 16;
            }
            p.len = 1;
            const i_end1_p: [*]const u8 = i_slice_p.ptr + i_slice_p.len;
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end1_p)) {
                self.state.buf_data[@intCast(buf_len)] = p.ptr[0];
                buf_len = (buf_len +% 1) & 15;
                p.ptr += 1;
            }
            p.len = 0;
        }
        self.state.buf_len = @as(u8, @truncate(buf_len));
        self.state.v0 = v0;
        self.state.v1 = v1;
        self.state.v2 = v2;
        self.state.v3 = v3;
        return;
    }

    pub fn checksumU32(self: *const Hasher) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        var ret: u32 = 0;
        var i: u32 = 0;
        var v_n: u32 = 0;
        var buf_u32: u32 = 0;
        if ((self.state.length_modulo_u32 >= 16) or self.state.length_overflows_u32) {
            ret +%= (self.state.v0 << 1) | (self.state.v0 >> 31);
            ret +%= (self.state.v1 << 7) | (self.state.v1 >> 25);
            ret +%= (self.state.v2 << 12) | (self.state.v2 >> 20);
            ret +%= (self.state.v3 << 18) | (self.state.v3 >> 14);
            ret +%= self.state.length_modulo_u32;
        } else {
            ret +%= 374761393;
            ret +%= self.state.length_modulo_u32;
        }
        v_n = 16;
        v_n = @as(u32, @min(v_n, @as(u32, self.state.buf_len)));
        if (4 <= v_n) {
            buf_u32 = (((@as(u32, self.state.buf_data[0])) | ((@as(u32, self.state.buf_data[1])) << 8)) | ((@as(u32, self.state.buf_data[2])) << 16)) | ((@as(u32, self.state.buf_data[3])) << 24);
            ret +%= buf_u32 *% 3266489917;
            ret = (ret << 17) | (ret >> 15);
            ret *%= 668265263;
            i = 4;
        }
        if (8 <= v_n) {
            buf_u32 = (((@as(u32, self.state.buf_data[4])) | ((@as(u32, self.state.buf_data[5])) << 8)) | ((@as(u32, self.state.buf_data[6])) << 16)) | ((@as(u32, self.state.buf_data[7])) << 24);
            ret +%= buf_u32 *% 3266489917;
            ret = (ret << 17) | (ret >> 15);
            ret *%= 668265263;
            i = 8;
        }
        if (12 <= v_n) {
            buf_u32 = (((@as(u32, self.state.buf_data[8])) | ((@as(u32, self.state.buf_data[9])) << 8)) | ((@as(u32, self.state.buf_data[10])) << 16)) | ((@as(u32, self.state.buf_data[11])) << 24);
            ret +%= buf_u32 *% 3266489917;
            ret = (ret << 17) | (ret >> 15);
            ret *%= 668265263;
            i = 12;
        }
        while (i < v_n) {
            ret +%= (@as(u32, self.state.buf_data[@intCast(i)])) *% 374761393;
            ret = (ret << 11) | (ret >> 21);
            ret *%= 2654435761;
            i +%= 1;
        }
        ret ^= ret >> 15;
        ret *%= 2246822519;
        ret ^= ret >> 13;
        ret *%= 3266489917;
        ret ^= ret >> 16;
        return ret;
    }
};

pub fn hash(bytes: []const u8) u32 {
    var h = Hasher.init();
    return h.updateU32(bytes);
}
