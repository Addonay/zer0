// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const Bitvec256 = base.Bitvec256;
const HasherBitvec256 = base.HasherBitvec256;
const InitializeOptions = base.InitializeOptions;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const Status = base.Status;
const byteDistance = base.byteDistance;
const makeBitvec256 = base.makeBitvec256;
const subsliceI = base.subsliceI;

const INITIAL_SHA256_H: [8]u32 = .{ 1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924, 528734635, 1541459225 };
const K: [64]u32 = .{
    1116352408, 1899447441, 3049323471, 3921009573, 961987163,  1508970993, 2453635748, 2870763221, 3624381080, 310598401,  607225278,  1426881987, 1925078388, 2162078206, 2614888103, 3248222580,
    3835390401, 4022224774, 264347078,  604807628,  770255983,  1249150122, 1555081692, 1996064986, 2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711, 113926993,  338241895,
    666307205,  773529912,  1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344,
    430227734,  506948616,  659060556,  883997877,  958139571,  1322822218, 1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298,
};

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
        buf_data: [64]u8 = @splat(0),
        h0: u32 = 0,
        h1: u32 = 0,
        h2: u32 = 0,
        h3: u32 = 0,
        h4: u32 = 0,
        h5: u32 = 0,
        h6: u32 = 0,
        h7: u32 = 0,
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

    pub inline fn hasherBitvec256(self: *Hasher) HasherBitvec256 {
        return HasherBitvec256.from(self);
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
        var new_lmu: u64 = 0;
        if ((self.state.length_modulo_u64 == 0) and !self.state.length_overflows_u64) {
            self.state.h0 = INITIAL_SHA256_H[0];
            self.state.h1 = INITIAL_SHA256_H[1];
            self.state.h2 = INITIAL_SHA256_H[2];
            self.state.h3 = INITIAL_SHA256_H[3];
            self.state.h4 = INITIAL_SHA256_H[4];
            self.state.h5 = INITIAL_SHA256_H[5];
            self.state.h6 = INITIAL_SHA256_H[6];
            self.state.h7 = INITIAL_SHA256_H[7];
        }
        new_lmu = self.state.length_modulo_u64 +% x.len;
        self.state.length_overflows_u64 = (new_lmu < self.state.length_modulo_u64) or self.state.length_overflows_u64;
        self.state.length_modulo_u64 = new_lmu;
        if (self.state.buf_len != 0) {
            while (self.state.buf_len < 64) {
                if (x.len <= 0) {
                    return;
                }
                self.state.buf_data[@intCast(self.state.buf_len)] = x.ptr[0];
                self.state.buf_len +%= 1;
                x = subsliceI(x, 1);
            }
            self.state.buf_len = 0;
            self.up(@as([*]u8, &self.state.buf_data)[0..64]);
        }
        self.up(x);
        return;
    }

    pub fn updateBitvec256(self: *Hasher, x: []const u8) Bitvec256 {
        if (self.state.magic != MAGIC_OK) {
            return makeBitvec256(0, 0, 0, 0);
        }
        self.update(x);
        return self.checksumBitvec256();
    }

    fn up(self: *Hasher, x: []const u8) void {
        var p: []const u8 = &.{};
        var v_w: [64]u32 = @splat(0);
        var w2: u32 = 0;
        var w15: u32 = 0;
        var s0: u32 = 0;
        var s1: u32 = 0;
        var t1: u32 = 0;
        var t2: u32 = 0;
        var v_a: u32 = 0;
        var v_b: u32 = 0;
        var c: u32 = 0;
        var d: u32 = 0;
        var e: u32 = 0;
        var f: u32 = 0;
        var v_g: u32 = 0;
        var v_h: u32 = 0;
        var i: u32 = 0;
        var buf_len: u32 = 0;
        v_a = self.state.h0;
        v_b = self.state.h1;
        c = self.state.h2;
        d = self.state.h3;
        e = self.state.h4;
        f = self.state.h5;
        v_g = self.state.h6;
        v_h = self.state.h7;
        {
            const i_slice_p: []const u8 = x;
            p.ptr = i_slice_p.ptr;
            p.len = 64;
            const i_end0_p: [*]const u8 = p.ptr + (((i_slice_p.len -% byteDistance(p.ptr, i_slice_p.ptr)) / 64) *% 64);
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end0_p)) {
                v_w[0] = ((((@as(u32, p.ptr[0])) << 24) | ((@as(u32, p.ptr[1])) << 16)) | ((@as(u32, p.ptr[2])) << 8)) | (@as(u32, p.ptr[3]));
                v_w[1] = ((((@as(u32, p.ptr[4])) << 24) | ((@as(u32, p.ptr[5])) << 16)) | ((@as(u32, p.ptr[6])) << 8)) | (@as(u32, p.ptr[7]));
                v_w[2] = ((((@as(u32, p.ptr[8])) << 24) | ((@as(u32, p.ptr[9])) << 16)) | ((@as(u32, p.ptr[10])) << 8)) | (@as(u32, p.ptr[11]));
                v_w[3] = ((((@as(u32, p.ptr[12])) << 24) | ((@as(u32, p.ptr[13])) << 16)) | ((@as(u32, p.ptr[14])) << 8)) | (@as(u32, p.ptr[15]));
                v_w[4] = ((((@as(u32, p.ptr[16])) << 24) | ((@as(u32, p.ptr[17])) << 16)) | ((@as(u32, p.ptr[18])) << 8)) | (@as(u32, p.ptr[19]));
                v_w[5] = ((((@as(u32, p.ptr[20])) << 24) | ((@as(u32, p.ptr[21])) << 16)) | ((@as(u32, p.ptr[22])) << 8)) | (@as(u32, p.ptr[23]));
                v_w[6] = ((((@as(u32, p.ptr[24])) << 24) | ((@as(u32, p.ptr[25])) << 16)) | ((@as(u32, p.ptr[26])) << 8)) | (@as(u32, p.ptr[27]));
                v_w[7] = ((((@as(u32, p.ptr[28])) << 24) | ((@as(u32, p.ptr[29])) << 16)) | ((@as(u32, p.ptr[30])) << 8)) | (@as(u32, p.ptr[31]));
                v_w[8] = ((((@as(u32, p.ptr[32])) << 24) | ((@as(u32, p.ptr[33])) << 16)) | ((@as(u32, p.ptr[34])) << 8)) | (@as(u32, p.ptr[35]));
                v_w[9] = ((((@as(u32, p.ptr[36])) << 24) | ((@as(u32, p.ptr[37])) << 16)) | ((@as(u32, p.ptr[38])) << 8)) | (@as(u32, p.ptr[39]));
                v_w[10] = ((((@as(u32, p.ptr[40])) << 24) | ((@as(u32, p.ptr[41])) << 16)) | ((@as(u32, p.ptr[42])) << 8)) | (@as(u32, p.ptr[43]));
                v_w[11] = ((((@as(u32, p.ptr[44])) << 24) | ((@as(u32, p.ptr[45])) << 16)) | ((@as(u32, p.ptr[46])) << 8)) | (@as(u32, p.ptr[47]));
                v_w[12] = ((((@as(u32, p.ptr[48])) << 24) | ((@as(u32, p.ptr[49])) << 16)) | ((@as(u32, p.ptr[50])) << 8)) | (@as(u32, p.ptr[51]));
                v_w[13] = ((((@as(u32, p.ptr[52])) << 24) | ((@as(u32, p.ptr[53])) << 16)) | ((@as(u32, p.ptr[54])) << 8)) | (@as(u32, p.ptr[55]));
                v_w[14] = ((((@as(u32, p.ptr[56])) << 24) | ((@as(u32, p.ptr[57])) << 16)) | ((@as(u32, p.ptr[58])) << 8)) | (@as(u32, p.ptr[59]));
                v_w[15] = ((((@as(u32, p.ptr[60])) << 24) | ((@as(u32, p.ptr[61])) << 16)) | ((@as(u32, p.ptr[62])) << 8)) | (@as(u32, p.ptr[63]));
                i = 16;
                while (i < 64) {
                    w2 = v_w[@as(usize, @intCast(i -% 2))];
                    s1 = ((w2 >> 10) ^ ((w2 << 15) | (w2 >> 17))) ^ ((w2 << 13) | (w2 >> 19));
                    w15 = v_w[@as(usize, @intCast(i -% 15))];
                    s0 = ((w15 >> 3) ^ ((w15 << 25) | (w15 >> 7))) ^ ((w15 << 14) | (w15 >> 18));
                    v_w[@intCast(i)] = ((s1 +% v_w[@as(usize, @intCast(i -% 7))]) +% s0) +% v_w[@as(usize, @intCast(i -% 16))];
                    i +%= 1;
                }
                i = 0;
                while (i < 64) {
                    t1 = v_h;
                    t1 +%= (((e << 26) | (e >> 6)) ^ ((e << 21) | (e >> 11))) ^ ((e << 7) | (e >> 25));
                    t1 +%= (e & f) ^ ((4294967295 ^ e) & v_g);
                    t1 +%= K[@intCast(i)];
                    t1 +%= v_w[@intCast(i)];
                    t2 = (((v_a << 30) | (v_a >> 2)) ^ ((v_a << 19) | (v_a >> 13))) ^ ((v_a << 10) | (v_a >> 22));
                    t2 +%= ((v_a & v_b) ^ (v_a & c)) ^ (v_b & c);
                    v_h = v_g;
                    v_g = f;
                    f = e;
                    e = d +% t1;
                    d = c;
                    c = v_b;
                    v_b = v_a;
                    v_a = t1 +% t2;
                    i +%= 1;
                }
                v_a +%= self.state.h0;
                self.state.h0 = v_a;
                v_b +%= self.state.h1;
                self.state.h1 = v_b;
                c +%= self.state.h2;
                self.state.h2 = c;
                d +%= self.state.h3;
                self.state.h3 = d;
                e +%= self.state.h4;
                self.state.h4 = e;
                f +%= self.state.h5;
                self.state.h5 = f;
                v_g +%= self.state.h6;
                self.state.h6 = v_g;
                v_h +%= self.state.h7;
                self.state.h7 = v_h;
                p.ptr += 64;
            }
            p.len = 1;
            const i_end1_p: [*]const u8 = i_slice_p.ptr + i_slice_p.len;
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end1_p)) {
                self.state.buf_data[@intCast(buf_len)] = p.ptr[0];
                buf_len = (buf_len +% 1) & 63;
                p.ptr += 1;
            }
            p.len = 0;
        }
        self.state.buf_len = @as(u32, @truncate(x.len & 63));
        return;
    }

    pub fn checksumBitvec256(self: *const Hasher) Bitvec256 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return makeBitvec256(0, 0, 0, 0);
        }
        var buf_len: u32 = 0;
        var buf_data: [64]u8 = @splat(0);
        var length_in_bits: u64 = 0;
        var v_w: [64]u32 = @splat(0);
        var w2: u32 = 0;
        var w15: u32 = 0;
        var s0: u32 = 0;
        var s1: u32 = 0;
        var t1: u32 = 0;
        var t2: u32 = 0;
        var h0: u32 = 0;
        var h1: u32 = 0;
        var h2: u32 = 0;
        var h3: u32 = 0;
        var h4: u32 = 0;
        var h5: u32 = 0;
        var h6: u32 = 0;
        var h7: u32 = 0;
        var v_a: u32 = 0;
        var v_b: u32 = 0;
        var c: u32 = 0;
        var d: u32 = 0;
        var e: u32 = 0;
        var f: u32 = 0;
        var v_g: u32 = 0;
        var v_h: u32 = 0;
        var i: u32 = 0;
        var final_block: bool = false;
        i = 0;
        while (i < 64) {
            buf_data[@intCast(i)] = self.state.buf_data[@intCast(i)];
            i +%= 1;
        }
        buf_len = self.state.buf_len & 63;
        if (buf_len < 56) {
            buf_data[@intCast(buf_len)] = 128;
            buf_len +%= 1;
            while (buf_len < 56) {
                buf_data[@intCast(buf_len)] = 0;
                buf_len +%= 1;
            }
            final_block = true;
        } else {
            buf_data[@intCast(buf_len)] = 128;
            buf_len +%= 1;
            while (buf_len < 64) {
                buf_data[@intCast(buf_len)] = 0;
                buf_len +%= 1;
            }
        }
        h0 = self.state.h0;
        v_a = h0;
        h1 = self.state.h1;
        v_b = h1;
        h2 = self.state.h2;
        c = h2;
        h3 = self.state.h3;
        d = h3;
        h4 = self.state.h4;
        e = h4;
        h5 = self.state.h5;
        f = h5;
        h6 = self.state.h6;
        v_g = h6;
        h7 = self.state.h7;
        v_h = h7;
        while (true) {
            if (final_block) {
                length_in_bits = self.state.length_modulo_u64 *% 8;
                buf_data[56] = @as(u8, @truncate(length_in_bits >> 56));
                buf_data[57] = @as(u8, @truncate(length_in_bits >> 48));
                buf_data[58] = @as(u8, @truncate(length_in_bits >> 40));
                buf_data[59] = @as(u8, @truncate(length_in_bits >> 32));
                buf_data[60] = @as(u8, @truncate(length_in_bits >> 24));
                buf_data[61] = @as(u8, @truncate(length_in_bits >> 16));
                buf_data[62] = @as(u8, @truncate(length_in_bits >> 8));
                buf_data[63] = @as(u8, @truncate(length_in_bits));
            }
            v_w[0] = ((((@as(u32, buf_data[0])) << 24) | ((@as(u32, buf_data[1])) << 16)) | ((@as(u32, buf_data[2])) << 8)) | (@as(u32, buf_data[3]));
            v_w[1] = ((((@as(u32, buf_data[4])) << 24) | ((@as(u32, buf_data[5])) << 16)) | ((@as(u32, buf_data[6])) << 8)) | (@as(u32, buf_data[7]));
            v_w[2] = ((((@as(u32, buf_data[8])) << 24) | ((@as(u32, buf_data[9])) << 16)) | ((@as(u32, buf_data[10])) << 8)) | (@as(u32, buf_data[11]));
            v_w[3] = ((((@as(u32, buf_data[12])) << 24) | ((@as(u32, buf_data[13])) << 16)) | ((@as(u32, buf_data[14])) << 8)) | (@as(u32, buf_data[15]));
            v_w[4] = ((((@as(u32, buf_data[16])) << 24) | ((@as(u32, buf_data[17])) << 16)) | ((@as(u32, buf_data[18])) << 8)) | (@as(u32, buf_data[19]));
            v_w[5] = ((((@as(u32, buf_data[20])) << 24) | ((@as(u32, buf_data[21])) << 16)) | ((@as(u32, buf_data[22])) << 8)) | (@as(u32, buf_data[23]));
            v_w[6] = ((((@as(u32, buf_data[24])) << 24) | ((@as(u32, buf_data[25])) << 16)) | ((@as(u32, buf_data[26])) << 8)) | (@as(u32, buf_data[27]));
            v_w[7] = ((((@as(u32, buf_data[28])) << 24) | ((@as(u32, buf_data[29])) << 16)) | ((@as(u32, buf_data[30])) << 8)) | (@as(u32, buf_data[31]));
            v_w[8] = ((((@as(u32, buf_data[32])) << 24) | ((@as(u32, buf_data[33])) << 16)) | ((@as(u32, buf_data[34])) << 8)) | (@as(u32, buf_data[35]));
            v_w[9] = ((((@as(u32, buf_data[36])) << 24) | ((@as(u32, buf_data[37])) << 16)) | ((@as(u32, buf_data[38])) << 8)) | (@as(u32, buf_data[39]));
            v_w[10] = ((((@as(u32, buf_data[40])) << 24) | ((@as(u32, buf_data[41])) << 16)) | ((@as(u32, buf_data[42])) << 8)) | (@as(u32, buf_data[43]));
            v_w[11] = ((((@as(u32, buf_data[44])) << 24) | ((@as(u32, buf_data[45])) << 16)) | ((@as(u32, buf_data[46])) << 8)) | (@as(u32, buf_data[47]));
            v_w[12] = ((((@as(u32, buf_data[48])) << 24) | ((@as(u32, buf_data[49])) << 16)) | ((@as(u32, buf_data[50])) << 8)) | (@as(u32, buf_data[51]));
            v_w[13] = ((((@as(u32, buf_data[52])) << 24) | ((@as(u32, buf_data[53])) << 16)) | ((@as(u32, buf_data[54])) << 8)) | (@as(u32, buf_data[55]));
            v_w[14] = ((((@as(u32, buf_data[56])) << 24) | ((@as(u32, buf_data[57])) << 16)) | ((@as(u32, buf_data[58])) << 8)) | (@as(u32, buf_data[59]));
            v_w[15] = ((((@as(u32, buf_data[60])) << 24) | ((@as(u32, buf_data[61])) << 16)) | ((@as(u32, buf_data[62])) << 8)) | (@as(u32, buf_data[63]));
            i = 16;
            while (i < 64) {
                w2 = v_w[@as(usize, @intCast(i -% 2))];
                s1 = ((w2 >> 10) ^ ((w2 << 15) | (w2 >> 17))) ^ ((w2 << 13) | (w2 >> 19));
                w15 = v_w[@as(usize, @intCast(i -% 15))];
                s0 = ((w15 >> 3) ^ ((w15 << 25) | (w15 >> 7))) ^ ((w15 << 14) | (w15 >> 18));
                v_w[@intCast(i)] = ((s1 +% v_w[@as(usize, @intCast(i -% 7))]) +% s0) +% v_w[@as(usize, @intCast(i -% 16))];
                i +%= 1;
            }
            i = 0;
            while (i < 64) {
                t1 = v_h;
                t1 +%= (((e << 26) | (e >> 6)) ^ ((e << 21) | (e >> 11))) ^ ((e << 7) | (e >> 25));
                t1 +%= (e & f) ^ ((4294967295 ^ e) & v_g);
                t1 +%= K[@intCast(i)];
                t1 +%= v_w[@intCast(i)];
                t2 = (((v_a << 30) | (v_a >> 2)) ^ ((v_a << 19) | (v_a >> 13))) ^ ((v_a << 10) | (v_a >> 22));
                t2 +%= ((v_a & v_b) ^ (v_a & c)) ^ (v_b & c);
                v_h = v_g;
                v_g = f;
                f = e;
                e = d +% t1;
                d = c;
                c = v_b;
                v_b = v_a;
                v_a = t1 +% t2;
                i +%= 1;
            }
            v_a +%= h0;
            v_b +%= h1;
            c +%= h2;
            d +%= h3;
            e +%= h4;
            f +%= h5;
            v_g +%= h6;
            v_h +%= h7;
            if (final_block) {
                break;
            }
            final_block = true;
            h0 = v_a;
            h1 = v_b;
            h2 = c;
            h3 = d;
            h4 = e;
            h5 = f;
            h6 = v_g;
            h7 = v_h;
            buf_len = 0;
            while (buf_len < 56) {
                buf_data[@intCast(buf_len)] = 0;
                buf_len +%= 1;
            }
        }
        return makeBitvec256(((@as(u64, v_h)) | ((@as(u64, v_g)) << 32)), (@as(u64, f)) | ((@as(u64, e)) << 32), (@as(u64, d)) | ((@as(u64, c)) << 32), (@as(u64, v_b)) | ((@as(u64, v_a)) << 32));
    }
};

/// SHA-256 digest in standard big-endian byte order.
pub fn hash(bytes: []const u8) [32]u8 {
    var h = Hasher.init();
    const words = h.updateBitvec256(bytes).elements_u64;
    var result: [32]u8 = undefined;
    for (0..4) |i| std.mem.writeInt(u64, result[i * 8 ..][0..8], words[3 - i], .big);
    return result;
}
