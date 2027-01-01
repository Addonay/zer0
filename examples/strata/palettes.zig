const std = @import("std");

pub const Palette = struct {
    name: []const u8,
    colors: [6]u24,
    sun: f32,

    pub fn css(self: Palette, storage: []u8) ![]const u8 {
        var out = std.Io.Writer.fixed(storage);
        try out.writeAll(":root {\n");
        for (self.colors, 1..) |rgb, i| {
            try out.print("  --strata-{d}: #{X:0>6};\n", .{ i, rgb });
        }
        try out.writeAll("}");
        return out.buffered();
    }
};

// Light source, horizon, sky, then three planes of the landscape.
pub const all = [_]Palette{
    .{
        .name = "Apricot dusk",
        .sun = 0.63,
        .colors = .{ 0xffefbe, 0xffbd82, 0xf48465, 0xc55259, 0x663751, 0x282039 },
    },
    .{
        .name = "Alpine mist",
        .sun = 0.43,
        .colors = .{ 0xf6f3dc, 0xc9e3d5, 0x87b8af, 0x4e8a88, 0x275761, 0x122e39 },
    },
    .{
        .name = "Blue hour",
        .sun = 0.57,
        .colors = .{ 0xffebd5, 0xd5c6ef, 0x878bdd, 0x5457ab, 0x333572, 0x191935 },
    },
    .{
        .name = "Canyon clay",
        .sun = 0.70,
        .colors = .{ 0xfff4cd, 0xf7d28e, 0xe49950, 0xc86334, 0x864128, 0x412627 },
    },
    .{
        .name = "Pine valley",
        .sun = 0.36,
        .colors = .{ 0xfaf0c2, 0xe0da91, 0xa7b877, 0x658d62, 0x315d50, 0x163732 },
    },
};
