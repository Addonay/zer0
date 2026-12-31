//! The app decides what to offer for the text so far.
const std = @import("std");
const zer0 = @import("zer0");

const cities = [_][]const u8{ "Amsterdam", "Athens", "Bangkok", "Berlin", "Bogotá", "Cairo", "Lagos", "Lima", "Lisbon", "London", "Nairobi", "Osaka", "Oslo", "Paris", "Quito", "Seoul" };

/// The text a field sends is borrowed, so this keeps a copy.
const Text = struct {
    bytes: [40]u8 = @splat(0),
    len: usize = 0,

    fn of(text: []const u8) Text {
        var t: Text = .{ .len = @min(text.len, 40) };
        @memcpy(t.bytes[0..t.len], text[0..t.len]);
        return t;
    }
};

pub const App = struct {
    pub const Action = union(enum) { typed: []const u8, chosen: usize };

    city: zer0.Cell(Text),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .city = try .create(graph, .{}) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const city = try v.read(self.city);
        var offers: [cities.len][]const u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .padding = .all(28) });
        try page.autocomplete(.city, .{
            .options = offers[0..offer(&city, &offers)],
            .value = city.bytes[0..city.len],
            .placeholder = "City",
            .accessible_name = "City",
            .change = .to(.typed),
            .choose = .to(.chosen),
        });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .typed => |text| try self.city.set(.of(text)),
            .chosen => |i| {
                const city = try self.city.get();
                var offers: [cities.len][]const u8 = undefined;
                if (i < offer(&city, &offers)) try self.city.set(.of(offers[i]));
            },
        }
    }

    /// The cities that start with what was typed, unless it is one already.
    fn offer(typed: *const Text, out: [][]const u8) usize {
        const text = typed.bytes[0..typed.len];
        var n: usize = 0;
        for (cities) |city| {
            if (!std.ascii.startsWithIgnoreCase(city, text) or city.len == text.len) continue;
            out[n] = city;
            n += 1;
        }
        return n;
    }
};

pub const main = zer0.entry(App, .{ .title = "Autocomplete", .width = 480, .height = 300 });
