//! A gallery of 7,300 pictures (`zig build run-gallery`): search, a filter by
//! shape, several chosen with Ctrl and Shift, and a sheet with what is known
//! of one. Only the rows in sight are made, so it is quick with any number.
//!
//! The pictures are drawn as coloured frames, so there are no files.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-gallery" });
    defer app.deinit();

    var gallery = try Gallery.init(init.gpa);
    defer gallery.deinit();
    _ = try app.open(&gallery, .{ .title = "Gallery", .width = 1280, .height = 860 });
    try app.run();
}

// ---- the pictures ----

const Shape = enum {
    landscape,
    portrait,
    square,
    panorama,

    fn name(shape: Shape) []const u8 {
        return shape_names[@as(usize, @backingInt(shape)) + 1];
    }

    /// Width over height.
    fn aspect(shape: Shape) f32 {
        return switch (shape) {
            .landscape => 1.5,
            .portrait => 0.75,
            .square => 1,
            .panorama => 2.6,
        };
    }
};

const shape_names = [_][]const u8{
    "All", "Landscape", "Portrait", "Square", "Panorama",
};

const places = [_][]const u8{
    "Harbour", "Dunes",  "Orchard", "Glacier", "Market",  "Canyon",
    "Lagoon",  "Meadow", "Station", "Summit",  "Archive", "Garden",
};

const Picture = struct {
    number: u32,
    place: []const u8,
    shape: Shape,
    hue: f32,
    kilobytes: u32,
    taken: z.Date,

    /// The same ones every time.
    fn make(random: std.Random, number: u32) Picture {
        const first: z.Date = .{ .year = 2020, .month = 1, .day = 1 };
        return .{
            .number = number,
            .place = places[random.uintLessThan(usize, places.len)],
            .shape = random.enumValue(Shape),
            .hue = random.float(f32),
            .kilobytes = random.intRangeLessThan(u32, 200, 9200),
            .taken = .fromDays(first.toDays() + random.uintLessThan(u16, 2000)),
        };
    }

    fn color(self: *const Picture, brightness: f32) z.ThemeColor {
        return .hsv(self.hue, 0.45, brightness);
    }

    fn matches(self: *const Picture, query: []const u8, shape: usize) bool {
        if (shape > 0 and @backingInt(self.shape) != shape - 1) return false;
        var buffer: [32]u8 = undefined;
        const name = std.fmt.bufPrint(&buffer, "{s} {d:0>4}", .{
            self.place, self.number,
        }) catch return false;
        return std.ascii.findIgnoreCase(name, query) != null;
    }
};

// ---- the app ----

const Gallery = struct {
    pub const Key = union(enum) { picture: u32, rows, close };
    const UI = z.UI(Gallery);

    const columns = 5;
    const sizes = [_][]const u8{ "Small", "Medium", "Large" };
    const heights = [_]f32{ 84, 112, 160 };

    gpa: std.mem.Allocator,
    pictures: []Picture,
    /// Which of them match, by their place in `pictures`.
    shown: std.ArrayList(u32) = .empty,
    /// Which of `shown` are chosen.
    chosen: z.Selection = .{},
    query: z.TextBuffer(64) = .init(""),
    shape: usize = 0,
    zoom: usize = 1,
    /// The one in the sheet, by its place in `shown`.
    open: ?usize = null,

    fn init(gpa: std.mem.Allocator) !Gallery {
        const pictures = try gpa.alloc(Picture, 7300);
        var random: std.Random.DefaultPrng = .init(4);
        for (pictures, 1..) |*picture, number| {
            picture.* = .make(random.random(), @intCast(number));
        }
        var self: Gallery = .{ .gpa = gpa, .pictures = pictures };
        errdefer self.deinit();
        try self.shown.ensureTotalCapacity(gpa, pictures.len);
        self.filter();
        return self;
    }

    fn deinit(self: *Gallery) void {
        self.shown.deinit(self.gpa);
        self.chosen.deinit(self.gpa);
        self.gpa.free(self.pictures);
    }

    pub fn view(self: *const Gallery, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            self.toolbar(ui),
            ui.divider(.horizontal),
            if (self.shown.items.len == 0) ui.emptyState(.{
                .title = "No pictures match",
                .text = "Try another word, or show every shape.",
                .icon = .search,
                .action = "Show all",
                .onAction = showAll,
                .style = s.grow(),
            }) else ui.list(.{
                .key = .rows,
                .label = "Pictures",
                .count = (self.shown.items.len + columns - 1) / columns,
                .row_height = heights[self.zoom] + 84,
                .row = row,
                .style = s.grow().py(2),
            }),
            if (self.open) |place| self.details(ui, place) else .empty,
        } });
    }

    fn toolbar(self: *const Gallery, ui: *UI) UI.Node {
        const chosen = self.chosen.count();
        const shown = self.shown.items.len;
        return ui.row(.{
            .style = s.px(4).py(2.5).gap(3).items(.center).rigid(),
            .children = &.{
                ui.text(.{
                    .value = "Gallery",
                    .heading = 1,
                    .style = s.text(.lg).font(.semibold),
                }),
                ui.text(.{
                    .value = if (chosen > 0)
                        ui.fmt("{d} chosen", .{chosen})
                    else
                        ui.fmt("{d} pictures", .{shown}),
                    .style = s.grow().text(.sm).fg(.muted).truncate(),
                }),
                if (chosen > 0) ui.iconButton(.{
                    .icon = .close,
                    .label = "Choose none",
                    .size = .sm,
                    .onClick = chooseNone,
                }) else .empty,
                ui.search(.{
                    .label = "Search pictures",
                    .placeholder = "Search pictures",
                    .value = self.query.text(),
                    .onChange = search,
                }),
                ui.segmented(.{
                    .label = "Shape",
                    .options = &shape_names,
                    .selected = self.shape,
                    .onChange = setShape,
                }),
                ui.segmented(.{
                    .label = "Size",
                    .options = &sizes,
                    .selected = self.zoom,
                    .onChange = setZoom,
                }),
            },
        });
    }

    /// One row of pictures. The list asks for those in sight.
    fn row(self: *const Gallery, ui: *UI, index: usize) UI.Node {
        var out = ui.beginRow(.{ .style = s.hFull().gap(3).px(4).py(1.5) });
        for (index * columns..(index + 1) * columns) |place| {
            out.append(if (place < self.shown.items.len)
                self.card(ui, place)
            else
                ui.spacer());
        }
        return out.end();
    }

    fn card(self: *const Gallery, ui: *UI, place: usize) UI.Node {
        const picture = &self.pictures[self.shown.items[place]];
        const title = ui.fmt("{s} {d:0>4}", .{ picture.place, picture.number });
        return ui.selectable(.{
            .index = place,
            .onSelect = UI.attempt(choose),
            .content = ui.card(.{
                .key = .{ .picture = picture.number },
                .label = title,
                .selected = self.chosen.contains(place),
                .onClick = ui.bind(show, place),
                .style = s.grow().p(2).gap(1.5),
                .children = &.{
                    frame(ui, picture, heights[self.zoom]),
                    ui.text(.{
                        .value = title,
                        .style = s.text(.sm).font(.semibold).truncate(),
                    }),
                    ui.text(.{
                        .value = ui.fmt("{s} · {s}", .{
                            picture.shape.name(), size(ui, picture),
                        }),
                        .style = s.text(.xs).fg(.muted).truncate(),
                    }),
                },
            }),
        });
    }

    /// The picture in its shape, on a ground that is as high for all.
    fn frame(ui: *UI, picture: *const Picture, height: f32) UI.Node {
        const aspect = picture.shape.aspect();
        const inner = height * @min(0.86, 1.3 / aspect);
        return ui.box(.{
            .style = s.hPx(height).center().rounded(.md).bg(picture.color(0.28)),
            .children = &.{ui.box(.{
                .style = s.hPx(inner).wPx(inner * aspect).rounded(.sm)
                    .bg(picture.color(0.78)),
            })},
        });
    }

    fn size(ui: *UI, picture: *const Picture) []const u8 {
        const megabytes = @as(f32, @floatFromInt(picture.kilobytes)) / 1000;
        return ui.fmt("{d:.1} MB", .{megabytes});
    }

    fn details(self: *const Gallery, ui: *UI, place: usize) UI.Node {
        const picture = &self.pictures[self.shown.items[place]];
        const title = ui.fmt("{s} {d:0>4}", .{ picture.place, picture.number });
        return ui.sheet(.{
            .label = title,
            .size = 380,
            .onDismiss = close,
            .children = &.{
                ui.row(.{ .style = s.items(.center), .children = &.{
                    ui.text(.{
                        .value = title,
                        .heading = 2,
                        .style = s.grow().text(.lg).font(.semibold),
                    }),
                    ui.iconButton(.{
                        .key = .close,
                        .icon = .close,
                        .label = "Close",
                        .onClick = close,
                    }),
                } }),
                frame(ui, picture, 240),
                fact(ui, "Shape", picture.shape.name()),
                fact(ui, "Size", size(ui, picture)),
                fact(ui, "Taken", ui.fmt("{f}", .{picture.taken})),
                fact(ui, "Number", ui.fmt("{d} of {d}", .{
                    picture.number, self.pictures.len,
                })),
                ui.row(.{ .style = s.gap(2).mt(2), .children = &.{
                    ui.button(.{
                        .label = "Previous",
                        .variant = .secondary,
                        .enabled = place > 0,
                        .onClick = ui.bind(show, place -| 1),
                    }),
                    ui.button(.{
                        .label = "Next",
                        .variant = .secondary,
                        .enabled = place + 1 < self.shown.items.len,
                        .onClick = ui.bind(show, place + 1),
                    }),
                } }),
            },
        });
    }

    fn fact(ui: *UI, name: []const u8, value: []const u8) UI.Node {
        return ui.row(.{ .style = s.gap(2).text(.sm), .children = &.{
            ui.text(.{ .value = name, .style = s.w(20).fg(.muted) }),
            ui.text(.{ .value = value }),
        } });
    }

    // ---- what can happen ----

    /// There is room for all of them, see `init`.
    fn filter(self: *Gallery) void {
        self.shown.clearRetainingCapacity();
        for (self.pictures, 0..) |*picture, i| {
            if (!picture.matches(self.query.text(), self.shape)) continue;
            self.shown.appendAssumeCapacity(@intCast(i));
        }
        self.chosen.clear();
        self.open = null;
    }

    fn search(self: *Gallery, query: []const u8) void {
        self.query.set(query);
        self.filter();
    }

    fn setShape(self: *Gallery, shape: usize) void {
        self.shape = shape;
        self.filter();
    }

    fn setZoom(self: *Gallery, index: usize) void {
        self.zoom = index;
    }

    fn showAll(self: *Gallery) void {
        self.query.clear();
        self.setShape(0);
    }

    fn choose(self: *Gallery, event: z.SelectEvent) !void {
        try self.chosen.apply(self.gpa, event, self.shown.items.len);
    }

    fn chooseNone(self: *Gallery) void {
        self.chosen.clear();
    }

    fn show(self: *Gallery, place: usize) void {
        self.open = place;
    }

    fn close(self: *Gallery) void {
        self.open = null;
    }
};

test "a search looks at place, number and shape" {
    var gallery = try Gallery.init(std.testing.allocator);
    defer gallery.deinit();
    gallery.search("harbour");
    try std.testing.expect(gallery.shown.items.len > 100);
    gallery.search("0042");
    try std.testing.expectEqual(1, gallery.shown.items.len);
    gallery.showAll();
    try std.testing.expectEqual(gallery.pictures.len, gallery.shown.items.len);
}
