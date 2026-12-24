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

pub const Hasher = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        state: u32 = 0,
        started: bool = false,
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

    pub fn update(self: *Hasher, x: []const u8) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        if (!self.state.started) {
            self.state.started = true;
            self.state.state = 1;
        }
        self.up(x);
        return;
    }

    pub fn updateU32(self: *Hasher, x: []const u8) u32 {
        if (self.state.magic != MAGIC_OK) {
            return 0;
        }
        self.update(x);
        return self.state.state;
    }

    fn up(self: *Hasher, x: []const u8) void {
        self.upDefault(x);
        return;
    }

    fn upDefault(self: *Hasher, arg_x: []const u8) void {
        var x: []const u8 = arg_x;
        var s1: u32 = 0;
        var s2: u32 = 0;
        var remaining: []const u8 = &.{};
        var p: []const u8 = &.{};
        s1 = self.state.state & 65535;
        s2 = self.state.state >> @intCast(32 -% 16);
        while (x.len > 0) {
            remaining = subsliceJ(x, 0);
            if (x.len > 5552) {
                remaining = subsliceI(x, 5552);
                x = subsliceJ(x, 5552);
            }
            {
                const i_slice_p: []const u8 = x;
                p.ptr = i_slice_p.ptr;
                p.len = 1;
                const i_end0_p: [*]const u8 = p.ptr + (((i_slice_p.len -% byteDistance(p.ptr, i_slice_p.ptr)) / 8) *% 8);
                while (@intFromPtr(p.ptr) < @intFromPtr(i_end0_p)) {
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                }
                p.len = 1;
                const i_end1_p: [*]const u8 = i_slice_p.ptr + i_slice_p.len;
                while (@intFromPtr(p.ptr) < @intFromPtr(i_end1_p)) {
                    s1 +%= @as(u32, p.ptr[0]);
                    s2 +%= s1;
                    p.ptr += 1;
                }
                p.len = 0;
            }
            s1 %= 65521;
            s2 %= 65521;
            x = remaining;
        }
        self.state.state = ((s2 & 65535) << 16) | (s1 & 65535);
        return;
    }

    pub fn checksumU32(self: *const Hasher) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.state;
    }
};

pub fn hash(bytes: []const u8) u32 {
    var h = Hasher.init();
    return h.updateU32(bytes);
}
