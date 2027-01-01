//! Things a view hands to the engine that are used after the view is done: the
//! data of a canvas, the source of a list's rows. Each is kept until nothing in
//! the window refers to it any more.
const std = @import("std");
const Screen = @import("screen.zig").Screen;

pub const Keeper = struct {
    gpa: std.mem.Allocator,
    items: std.ArrayList(Item) = .empty,
    /// How many were in use at the last `sweep`.
    settled: usize = 0,
    names: std.StringHashMapUnmanaged(void) = .empty,
    live: std.AutoHashMapUnmanaged(usize, bool) = .empty,

    const Item = struct {
        address: usize,
        destroy: *const fn (std.mem.Allocator, usize) void,
    };

    pub fn init(gpa: std.mem.Allocator) Keeper {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Keeper) void {
        for (self.items.items) |item| item.destroy(self.gpa, item.address);
        self.items.deinit(self.gpa);
        self.live.deinit(self.gpa);
        var names = self.names.keyIterator();
        while (names.next()) |name| self.gpa.free(name.*);
        self.names.deinit(self.gpa);
    }

    /// A copy of `value` that stays where it is.
    pub fn keep(self: *Keeper, value: anytype) !*@TypeOf(value) {
        const T = @TypeOf(value);
        try self.items.ensureUnusedCapacity(self.gpa, 1);
        const kept = try self.gpa.create(T);
        kept.* = value;
        self.items.appendAssumeCapacity(.{
            .address = @intFromPtr(kept),
            .destroy = struct {
                fn destroy(gpa: std.mem.Allocator, address: usize) void {
                    const old: *T = @ptrFromInt(address);
                    if (comptime isOwner(T)) old.deinit(gpa);
                    gpa.destroy(old);
                }
            }.destroy,
        });
        return kept;
    }

    fn isOwner(comptime T: type) bool {
        return @typeInfo(T) == .@"struct" and @hasDecl(T, "deinit");
    }

    /// A name that is used for as long as the window is open, kept once.
    pub fn text(self: *Keeper, name: []const u8) ![]const u8 {
        const entry = try self.names.getOrPut(self.gpa, name);
        if (!entry.found_existing) {
            entry.key_ptr.* = self.gpa.dupe(u8, name) catch |err| {
                _ = self.names.remove(name);
                return err;
            };
        }
        return entry.key_ptr.*;
    }

    pub fn grewMuch(self: *const Keeper) bool {
        return self.items.items.len > self.settled * 2 + 64;
    }

    /// Free what the screen no longer uses. Only between builds: what a build
    /// in progress keeps is not on the screen yet.
    pub fn sweep(self: *Keeper, screen: Screen) void {
        self.live.clearRetainingCapacity();
        self.live.ensureTotalCapacity(self.gpa, @intCast(self.items.items.len)) catch return;
        for (self.items.items) |item| self.live.putAssumeCapacity(item.address, false);
        screen.eachUsed(self, markUsed);

        var left: usize = 0;
        for (self.items.items) |item| {
            if (self.live.get(item.address).?) {
                self.items.items[left] = item;
                left += 1;
            } else item.destroy(self.gpa, item.address);
        }
        self.items.shrinkRetainingCapacity(left);
        self.settled = left;
    }

    fn markUsed(raw: *anyopaque, used: *anyopaque) void {
        const self: *Keeper = @ptrCast(@alignCast(raw));
        if (self.live.getPtr(@intFromPtr(used))) |mark| mark.* = true;
    }
};
