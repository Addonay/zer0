//! Component descriptor registry and lifecycle hook interface supporting
//! both built-in controls and user-defined typed components.
const std = @import("std");
const ids = @import("../../ui/ids.zig");

pub const LifecycleHooks = struct {
    on_mount: ?*const fn (mount: ids.MountId, ctx: ?*anyopaque) void = null,
    on_unmount: ?*const fn (mount: ids.MountId, ctx: ?*anyopaque) void = null,
    on_update: ?*const fn (mount: ids.MountId, ctx: ?*anyopaque) void = null,
};

pub const ComponentDesc = struct {
    kind: ids.ComponentKindId,
    name: []const u8,
    is_container: bool = false,
    is_actionable: bool = false,
    hooks: LifecycleHooks = .{},
};

pub const ComponentRegistry = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMap(ids.ComponentKindId, ComponentDesc),

    pub fn init(allocator: std.mem.Allocator) !ComponentRegistry {
        var reg: ComponentRegistry = .{
            .allocator = allocator,
            .entries = std.AutoHashMap(ids.ComponentKindId, ComponentDesc).init(allocator),
        };
        errdefer reg.deinit();
        try reg.registerBuiltins();
        return reg;
    }

    pub fn deinit(self: *ComponentRegistry) void {
        self.entries.deinit();
        self.* = undefined;
    }

    fn registerBuiltins(self: *ComponentRegistry) !void {
        const builtins = [_]ComponentDesc{
            .{ .kind = .root, .name = "root", .is_container = true },
            .{ .kind = .row, .name = "row", .is_container = true },
            .{ .kind = .column, .name = "column", .is_container = true },
            .{ .kind = .overlay, .name = "overlay", .is_container = true },
            .{ .kind = .stack, .name = "stack", .is_container = true },
            .{ .kind = .layer, .name = "layer", .is_container = true },
            .{ .kind = .panel, .name = "panel", .is_container = true },
            .{ .kind = .label, .name = "label" },
            .{ .kind = .heading, .name = "heading" },
            .{ .kind = .number, .name = "number" },
            .{ .kind = .button, .name = "button", .is_actionable = true },
            .{ .kind = .control, .name = "control", .is_container = true, .is_actionable = true },
            .{ .kind = .icon, .name = "icon" },
            .{ .kind = .image, .name = "image" },
            .{ .kind = .spacer, .name = "spacer" },
            .{ .kind = .focus_ring, .name = "focus_ring" },
            .{ .kind = .input, .name = "input", .is_actionable = true },
            .{ .kind = .canvas, .name = "canvas" },
            .{ .kind = .dialog, .name = "dialog", .is_container = true },
            .{ .kind = .portal, .name = "portal", .is_container = true },
            .{ .kind = .theme, .name = "theme", .is_container = true },
            .{ .kind = .scroll, .name = "scroll", .is_container = true },
            .{ .kind = .virtual_list, .name = "virtual_list", .is_container = true },
            .{ .kind = .combobox, .name = "combobox", .is_container = true, .is_actionable = true },
            .{ .kind = .option_row, .name = "option_row", .is_actionable = true },
        };
        for (builtins) |desc| try self.register(desc);
    }

    pub fn register(self: *ComponentRegistry, desc: ComponentDesc) !void {
        try self.entries.put(desc.kind, desc);
    }

    pub fn registerType(
        self: *ComponentRegistry,
        comptime T: type,
        is_container: bool,
        hooks: LifecycleHooks,
    ) !ids.ComponentKindId {
        const kind = ids.ComponentKindId.ofType(T);
        try self.register(.{
            .kind = kind,
            .name = @typeName(T),
            .is_container = is_container,
            .hooks = hooks,
        });
        return kind;
    }

    pub fn lookup(self: *const ComponentRegistry, kind: ids.ComponentKindId) ?ComponentDesc {
        return self.entries.get(kind);
    }

    pub fn nameOf(self: *const ComponentRegistry, kind: ids.ComponentKindId) []const u8 {
        return if (self.lookup(kind)) |desc| desc.name else "custom";
    }
};

test "component registry registers built-ins and custom Zig component types" {
    var reg = try ComponentRegistry.init(std.testing.allocator);
    defer reg.deinit();

    try std.testing.expectEqualStrings("button", reg.nameOf(.button));
    try std.testing.expect(reg.lookup(.button).?.is_actionable);
    try std.testing.expect(reg.lookup(.row).?.is_container);

    const CustomCard = struct { title: []const u8 };
    const cid = try reg.registerType(CustomCard, true, .{});
    try std.testing.expect(!cid.isBuiltIn());
    try std.testing.expect(reg.lookup(cid).?.is_container);
}
