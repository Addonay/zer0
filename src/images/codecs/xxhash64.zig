// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const HasherU64 = base.HasherU64;
const InitializeOptions = base.InitializeOptions;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const Status = base.Status;
const byteDistance = base.byteDistance;
const subsliceI = base.subsliceI;

pub const XXH_PRIME64_1 = 11400714785074694791;
pub const XXH_PRIME64_2 = 14029467366897019727;
pub const XXH_PRIME64_3 = 1609587929392839161;
pub const XXH_PRIME64_4 = 9650029242287828579;
pub const XXH_PRIME64_5 = 2870177450012600261;
pub const INITIAL_V0 = 6983438078262162902;
pub const INITIAL_V1 = 14029467366897019727;
pub const INITIAL_V2 = 0;
pub const INITIAL_V3 = 7046029288634856825;

pub const Hasher = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        length_modulo_u64: u64 = 0,
        length_overflows_u64: bool = false,
        padding0: u8 = 0,
        padding1: u8 = 0,
        padding2: u8 = 0,
        buf_len: u32 = 0,
        buf_data: [32]u8 = @splat(0),
        v0: u64 = 0,
        v1: u64 = 0,
        v2: u64 = 0,
        v3: u64 = 0,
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

    pub inline fn hasherU64(self: *Hasher) HasherU64 {
        return HasherU64.from(self);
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

    pub fn update(self: *Hasher, x: []const u8) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        if ((self.state.length_modulo_u64 == 0) and !self.state.length_overflows_u64) {
            self.state.v0 = 6983438078262162902;
            self.state.v1 = 14029467366897019727;
            self.state.v2 = 0;
            self.state.v3 = 7046029288634856825;
        }
        self.up(x);
        return;
    }

    pub fn updateU64(self: *Hasher, x: []const u8) u64 {
        if (self.state.magic != MAGIC_OK) {
            return 0;
        }
        self.update(x);
        return self.checksumU64();
    }

    fn up(self: *Hasher, arg_x: []const u8) void {
        var x: []const u8 = arg_x;
        var new_lmu: u64 = 0;
        var buf_u64: u64 = 0;
        var buf_len: u32 = 0;
        var v0: u64 = 0;
        var v1: u64 = 0;
        var v2: u64 = 0;
        var v3: u64 = 0;
        var p: []const u8 = &.{};
        new_lmu = self.state.length_modulo_u64 +% x.len;
        self.state.length_overflows_u64 = (new_lmu < self.state.length_modulo_u64) or self.state.length_overflows_u64;
        self.state.length_modulo_u64 = new_lmu;
        while (true) {
            if (self.state.buf_len >= 32) {
                buf_u64 = (((((((@as(u64, self.state.buf_data[0])) | ((@as(u64, self.state.buf_data[1])) << 8)) | ((@as(u64, self.state.buf_data[2])) << 16)) | ((@as(u64, self.state.buf_data[3])) << 24)) | ((@as(u64, self.state.buf_data[4])) << 32)) | ((@as(u64, self.state.buf_data[5])) << 40)) | ((@as(u64, self.state.buf_data[6])) << 48)) | ((@as(u64, self.state.buf_data[7])) << 56);
                v0 = self.state.v0 +% (buf_u64 *% 14029467366897019727);
                v0 = (v0 << 31) | (v0 >> 33);
                self.state.v0 = v0 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, self.state.buf_data[8])) | ((@as(u64, self.state.buf_data[9])) << 8)) | ((@as(u64, self.state.buf_data[10])) << 16)) | ((@as(u64, self.state.buf_data[11])) << 24)) | ((@as(u64, self.state.buf_data[12])) << 32)) | ((@as(u64, self.state.buf_data[13])) << 40)) | ((@as(u64, self.state.buf_data[14])) << 48)) | ((@as(u64, self.state.buf_data[15])) << 56);
                v1 = self.state.v1 +% (buf_u64 *% 14029467366897019727);
                v1 = (v1 << 31) | (v1 >> 33);
                self.state.v1 = v1 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, self.state.buf_data[16])) | ((@as(u64, self.state.buf_data[17])) << 8)) | ((@as(u64, self.state.buf_data[18])) << 16)) | ((@as(u64, self.state.buf_data[19])) << 24)) | ((@as(u64, self.state.buf_data[20])) << 32)) | ((@as(u64, self.state.buf_data[21])) << 40)) | ((@as(u64, self.state.buf_data[22])) << 48)) | ((@as(u64, self.state.buf_data[23])) << 56);
                v2 = self.state.v2 +% (buf_u64 *% 14029467366897019727);
                v2 = (v2 << 31) | (v2 >> 33);
                self.state.v2 = v2 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, self.state.buf_data[24])) | ((@as(u64, self.state.buf_data[25])) << 8)) | ((@as(u64, self.state.buf_data[26])) << 16)) | ((@as(u64, self.state.buf_data[27])) << 24)) | ((@as(u64, self.state.buf_data[28])) << 32)) | ((@as(u64, self.state.buf_data[29])) << 40)) | ((@as(u64, self.state.buf_data[30])) << 48)) | ((@as(u64, self.state.buf_data[31])) << 56);
                v3 = self.state.v3 +% (buf_u64 *% 14029467366897019727);
                v3 = (v3 << 31) | (v3 >> 33);
                self.state.v3 = v3 *% 11400714785074694791;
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
        buf_len = self.state.buf_len & 31;
        v0 = self.state.v0;
        v1 = self.state.v1;
        v2 = self.state.v2;
        v3 = self.state.v3;
        {
            const i_slice_p: []const u8 = x;
            p.ptr = i_slice_p.ptr;
            p.len = 32;
            const i_end0_p: [*]const u8 = p.ptr + (((i_slice_p.len -% byteDistance(p.ptr, i_slice_p.ptr)) / 32) *% 32);
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end0_p)) {
                buf_u64 = (((((((@as(u64, p.ptr[0])) | ((@as(u64, p.ptr[1])) << 8)) | ((@as(u64, p.ptr[2])) << 16)) | ((@as(u64, p.ptr[3])) << 24)) | ((@as(u64, p.ptr[4])) << 32)) | ((@as(u64, p.ptr[5])) << 40)) | ((@as(u64, p.ptr[6])) << 48)) | ((@as(u64, p.ptr[7])) << 56);
                v0 = v0 +% (buf_u64 *% 14029467366897019727);
                v0 = (v0 << 31) | (v0 >> 33);
                v0 = v0 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, p.ptr[8])) | ((@as(u64, p.ptr[9])) << 8)) | ((@as(u64, p.ptr[10])) << 16)) | ((@as(u64, p.ptr[11])) << 24)) | ((@as(u64, p.ptr[12])) << 32)) | ((@as(u64, p.ptr[13])) << 40)) | ((@as(u64, p.ptr[14])) << 48)) | ((@as(u64, p.ptr[15])) << 56);
                v1 = v1 +% (buf_u64 *% 14029467366897019727);
                v1 = (v1 << 31) | (v1 >> 33);
                v1 = v1 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, p.ptr[16])) | ((@as(u64, p.ptr[17])) << 8)) | ((@as(u64, p.ptr[18])) << 16)) | ((@as(u64, p.ptr[19])) << 24)) | ((@as(u64, p.ptr[20])) << 32)) | ((@as(u64, p.ptr[21])) << 40)) | ((@as(u64, p.ptr[22])) << 48)) | ((@as(u64, p.ptr[23])) << 56);
                v2 = v2 +% (buf_u64 *% 14029467366897019727);
                v2 = (v2 << 31) | (v2 >> 33);
                v2 = v2 *% 11400714785074694791;
                buf_u64 = (((((((@as(u64, p.ptr[24])) | ((@as(u64, p.ptr[25])) << 8)) | ((@as(u64, p.ptr[26])) << 16)) | ((@as(u64, p.ptr[27])) << 24)) | ((@as(u64, p.ptr[28])) << 32)) | ((@as(u64, p.ptr[29])) << 40)) | ((@as(u64, p.ptr[30])) << 48)) | ((@as(u64, p.ptr[31])) << 56);
                v3 = v3 +% (buf_u64 *% 14029467366897019727);
                v3 = (v3 << 31) | (v3 >> 33);
                v3 = v3 *% 11400714785074694791;
                p.ptr += 32;
            }
            p.len = 1;
            const i_end1_p: [*]const u8 = i_slice_p.ptr + i_slice_p.len;
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end1_p)) {
                self.state.buf_data[@intCast(buf_len)] = p.ptr[0];
                buf_len = (buf_len +% 1) & 31;
                p.ptr += 1;
            }
            p.len = 0;
        }
        self.state.buf_len = buf_len;
        self.state.v0 = v0;
        self.state.v1 = v1;
        self.state.v2 = v2;
        self.state.v3 = v3;
        return;
    }

    pub fn checksumU64(self: *const Hasher) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        var ret: u64 = 0;
        var v0: u64 = 0;
        var v1: u64 = 0;
        var v2: u64 = 0;
        var v3: u64 = 0;
        var i: u32 = 0;
        var v_i8: u32 = 0;
        var v_n: u32 = 0;
        var buf_u32: u32 = 0;
        var buf_u64: u64 = 0;
        if ((self.state.length_modulo_u64 >= 32) or self.state.length_overflows_u64) {
            ret +%= (self.state.v0 << 1) | (self.state.v0 >> 63);
            ret +%= (self.state.v1 << 7) | (self.state.v1 >> 57);
            ret +%= (self.state.v2 << 12) | (self.state.v2 >> 52);
            ret +%= (self.state.v3 << 18) | (self.state.v3 >> 46);
            v0 = self.state.v0 *% 14029467366897019727;
            v0 = (v0 << 31) | (v0 >> 33);
            v0 *%= 11400714785074694791;
            v1 = self.state.v1 *% 14029467366897019727;
            v1 = (v1 << 31) | (v1 >> 33);
            v1 *%= 11400714785074694791;
            v2 = self.state.v2 *% 14029467366897019727;
            v2 = (v2 << 31) | (v2 >> 33);
            v2 *%= 11400714785074694791;
            v3 = self.state.v3 *% 14029467366897019727;
            v3 = (v3 << 31) | (v3 >> 33);
            v3 *%= 11400714785074694791;
            ret = ((ret ^ v0) *% 11400714785074694791) +% 9650029242287828579;
            ret = ((ret ^ v1) *% 11400714785074694791) +% 9650029242287828579;
            ret = ((ret ^ v2) *% 11400714785074694791) +% 9650029242287828579;
            ret = ((ret ^ v3) *% 11400714785074694791) +% 9650029242287828579;
            ret +%= self.state.length_modulo_u64;
        } else {
            ret +%= 2870177450012600261;
            ret +%= self.state.length_modulo_u64;
        }
        v_n = 32;
        v_n = @as(u32, @min(v_n, self.state.buf_len));
        if (8 <= v_n) {
            buf_u64 = (((((((@as(u64, self.state.buf_data[0])) | ((@as(u64, self.state.buf_data[1])) << 8)) | ((@as(u64, self.state.buf_data[2])) << 16)) | ((@as(u64, self.state.buf_data[3])) << 24)) | ((@as(u64, self.state.buf_data[4])) << 32)) | ((@as(u64, self.state.buf_data[5])) << 40)) | ((@as(u64, self.state.buf_data[6])) << 48)) | ((@as(u64, self.state.buf_data[7])) << 56);
            buf_u64 *%= 14029467366897019727;
            buf_u64 = (buf_u64 << 31) | (buf_u64 >> 33);
            buf_u64 *%= 11400714785074694791;
            ret ^= buf_u64;
            ret = (ret << 27) | (ret >> 37);
            ret *%= 11400714785074694791;
            ret +%= 9650029242287828579;
            i = 8;
        }
        if (16 <= v_n) {
            buf_u64 = (((((((@as(u64, self.state.buf_data[8])) | ((@as(u64, self.state.buf_data[9])) << 8)) | ((@as(u64, self.state.buf_data[10])) << 16)) | ((@as(u64, self.state.buf_data[11])) << 24)) | ((@as(u64, self.state.buf_data[12])) << 32)) | ((@as(u64, self.state.buf_data[13])) << 40)) | ((@as(u64, self.state.buf_data[14])) << 48)) | ((@as(u64, self.state.buf_data[15])) << 56);
            buf_u64 *%= 14029467366897019727;
            buf_u64 = (buf_u64 << 31) | (buf_u64 >> 33);
            buf_u64 *%= 11400714785074694791;
            ret ^= buf_u64;
            ret = (ret << 27) | (ret >> 37);
            ret *%= 11400714785074694791;
            ret +%= 9650029242287828579;
            i = 16;
        }
        if (24 <= v_n) {
            buf_u64 = (((((((@as(u64, self.state.buf_data[16])) | ((@as(u64, self.state.buf_data[17])) << 8)) | ((@as(u64, self.state.buf_data[18])) << 16)) | ((@as(u64, self.state.buf_data[19])) << 24)) | ((@as(u64, self.state.buf_data[20])) << 32)) | ((@as(u64, self.state.buf_data[21])) << 40)) | ((@as(u64, self.state.buf_data[22])) << 48)) | ((@as(u64, self.state.buf_data[23])) << 56);
            buf_u64 *%= 14029467366897019727;
            buf_u64 = (buf_u64 << 31) | (buf_u64 >> 33);
            buf_u64 *%= 11400714785074694791;
            ret ^= buf_u64;
            ret = (ret << 27) | (ret >> 37);
            ret *%= 11400714785074694791;
            ret +%= 9650029242287828579;
            i = 24;
        }
        if ((v_n & 4) != 0) {
            v_i8 = i & 24;
            buf_u32 = (((@as(u32, self.state.buf_data[@intCast(v_i8)])) | ((@as(u32, self.state.buf_data[@as(usize, @intCast(v_i8 +% 1))])) << 8)) | ((@as(u32, self.state.buf_data[@as(usize, @intCast(v_i8 +% 2))])) << 16)) | ((@as(u32, self.state.buf_data[@as(usize, @intCast(v_i8 +% 3))])) << 24);
            ret ^= (@as(u64, buf_u32)) *% 11400714785074694791;
            ret = (ret << 23) | (ret >> 41);
            ret *%= 14029467366897019727;
            ret +%= 1609587929392839161;
            i = v_i8 +% 4;
        }
        while (i < v_n) {
            ret ^= (@as(u64, self.state.buf_data[@intCast(i)])) *% 2870177450012600261;
            ret = (ret << 11) | (ret >> 53);
            ret *%= 11400714785074694791;
            i +%= 1;
        }
        ret ^= ret >> 33;
        ret *%= 14029467366897019727;
        ret ^= ret >> 29;
        ret *%= 1609587929392839161;
        ret ^= ret >> 32;
        return ret;
    }
};

pub fn hash(bytes: []const u8) u64 {
    var h = Hasher.init();
    return h.updateU64(bytes);
}
