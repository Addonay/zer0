//! Controls to choose one of many: a list, a day, a colour.
const std = @import("std");
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

const sizes = [_][]const u8{ "Small", "Medium", "Large", "Extra large" };
const ranges = [_][]const u8{ "Day", "Week", "Month", "Year" };
const cities = [_][]const u8{
    "Amsterdam", "Athens", "Auckland", "Bangkok", "Berlin",
    "Bogotá",
    "Cairo",     "Lagos",  "Lima",     "Lisbon",  "London",
    "Nairobi",   "Osaka",  "Oslo",     "Paris",   "Quito",
    "Rome",      "Seoul",  "Sydney",   "Tokyo",   "Vienna",
};
const swatches = [_]z.Color{
    .hex(0xe5484d),
    .hex(0xf76b15),
    .hex(0xffc53d),
    .hex(0x46a758),
    .hex(0x0090ff),
    .hex(0x8e4ec6),
};
const today: z.Date = .{ .year = 2027, .month = 1, .day = 14 };

pub const Choosing = struct {
    const UI = z.UI(Choosing);

    size: ?usize = null,
    city: z.TextBuffer(40) = .{},
    range: usize = 1,
    day: ?z.Date = null,
    color: z.Color = .hex(0x0090ff),

    pub fn view(self: *const Choosing, ui: *UI) UI.Node {
        var buffer: [cities.len][]const u8 = undefined;
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "Choosing"),
            parts.caption(ui, "Select"),
            ui.select(.{
                .label = "Size",
                .options = &sizes,
                .selected = self.size,
                .placeholder = "Pick a size",
                .onChange = setSize,
            }),
            parts.caption(ui, "Autocomplete"),
            ui.autocomplete(.{
                .label = "City",
                .options = self.offers(&buffer),
                .value = self.city.text(),
                .placeholder = "City",
                .onChange = typeCity,
                .onChoose = chooseCity,
            }),
            parts.caption(ui, "Segmented"),
            ui.segmented(.{
                .label = "Range",
                .options = &ranges,
                .selected = self.range,
                .onChange = setRange,
            }),
            parts.caption(ui, "Date picker, and the calendar in it"),
            ui.datePicker(.{
                .label = "Due",
                .value = self.day,
                .today = today,
                .onChange = setDay,
            }),
            ui.calendar(.{
                .value = self.day,
                .today = today,
                .onChange = setDay,
            }),
            parts.caption(ui, "Colour picker"),
            ui.colorPicker(.{
                .value = self.color,
                .alpha = true,
                .swatches = &swatches,
                .onChange = setColor,
            }),
        } });
    }

    /// The cities that start with what was typed, unless it is one already.
    fn offers(self: *const Choosing, buffer: [][]const u8) []const []const u8 {
        const typed = self.city.text();
        var found: std.ArrayList([]const u8) = .initBuffer(buffer);
        for (cities) |city| {
            if (!std.ascii.startsWithIgnoreCase(city, typed)) continue;
            if (city.len > typed.len) found.appendAssumeCapacity(city);
        }
        return found.items;
    }

    fn setSize(self: *Choosing, index: usize) void {
        self.size = index;
    }

    fn typeCity(self: *Choosing, text: []const u8) void {
        self.city.set(text);
    }

    fn chooseCity(self: *Choosing, index: usize) void {
        var buffer: [cities.len][]const u8 = undefined;
        const found = self.offers(&buffer);
        if (index < found.len) self.city.set(found[index]);
    }

    fn setRange(self: *Choosing, index: usize) void {
        self.range = index;
    }

    fn setDay(self: *Choosing, day: z.Date) void {
        self.day = day;
    }

    fn setColor(self: *Choosing, color: z.Color) void {
        self.color = color;
    }
};
