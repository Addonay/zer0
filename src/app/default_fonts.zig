//! Where common Linux distributions install the UI fonts zer0 prefers.
const std = @import("std");
const FontStyle = @import("../renderer/text_system.zig").FontStyle;

pub const Face = struct {
    family: []const u8,
    /// Path up to the variant suffix.
    prefix: []const u8,
    regular: []const u8 = "-Regular",
};

/// The regular face comes first; the rest are optional.
pub const variants = [_]struct { suffix: []const u8, weight: u16, style: FontStyle = .normal }{
    .{ .suffix = "-Regular", .weight = 400 },
    .{ .suffix = "-Medium", .weight = 500 },
    .{ .suffix = "-SemiBold", .weight = 600 },
    .{ .suffix = "-Bold", .weight = 700 },
    .{ .suffix = "-Italic", .weight = 400, .style = .italic },
    .{ .suffix = "-BoldItalic", .weight = 700, .style = .italic },
};

pub const sans = [_]Face{
    .{ .family = "Noto Sans", .prefix = "/usr/share/fonts/google-noto/NotoSans" }, // Fedora
    .{ .family = "Noto Sans", .prefix = "/usr/share/fonts/truetype/noto/NotoSans" }, // Debian, Ubuntu
    .{ .family = "Noto Sans", .prefix = "/usr/share/fonts/noto/NotoSans" }, // Arch, Alpine
    .{ .family = "Liberation Sans", .prefix = "/usr/share/fonts/liberation-sans-fonts/LiberationSans" },
    .{ .family = "Liberation Sans", .prefix = "/usr/share/fonts/truetype/liberation/LiberationSans" },
    .{ .family = "Liberation Sans", .prefix = "/usr/share/fonts/liberation/LiberationSans" },
    .{ .family = "Adwaita Sans", .prefix = "/usr/share/fonts/adwaita-sans-fonts/AdwaitaSans" },
    .{ .family = "DejaVu Sans", .prefix = "/usr/share/fonts/truetype/dejavu/DejaVuSans", .regular = "" },
    .{ .family = "DejaVu Sans", .prefix = "/usr/share/fonts/TTF/DejaVuSans", .regular = "" },
};

pub const mono = [_]Face{
    .{ .family = "Adwaita Mono", .prefix = "/usr/share/fonts/adwaita-mono-fonts/AdwaitaMono" },
    .{ .family = "Liberation Mono", .prefix = "/usr/share/fonts/liberation-mono-fonts/LiberationMono" },
    .{ .family = "Liberation Mono", .prefix = "/usr/share/fonts/truetype/liberation/LiberationMono" },
    .{ .family = "Liberation Mono", .prefix = "/usr/share/fonts/liberation/LiberationMono" },
    .{ .family = "DejaVu Sans Mono", .prefix = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono", .regular = "" },
    .{ .family = "DejaVu Sans Mono", .prefix = "/usr/share/fonts/TTF/DejaVuSansMono", .regular = "" },
    .{ .family = "Noto Sans Mono", .prefix = "/usr/share/fonts/google-noto-vf/NotoSansMono[wght]", .regular = "" },
};

pub const arabic = [_][]const u8{
    "/usr/share/fonts/google-noto-vf/NotoSansArabic[wght].ttf",
    "/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf",
    "/usr/share/fonts/noto/NotoSansArabic-Regular.ttf",
    // Without Noto, DejaVu Sans and FreeSerif still cover Arabic.
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/TTF/DejaVuSans.ttf",
    "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/freefont/FreeSerif.ttf",
};

/// The regular face of the first `sans` family installed, written into
/// `buf`. Null when none is.
pub fn findSans(io: anytype, buf: []u8) ?[]const u8 {
    for (sans) |f| {
        const path = std.fmt.bufPrint(buf, "{s}{s}.ttf", .{ f.prefix, f.regular }) catch continue;
        if (exists(io, path)) return path;
    }
    return null;
}

/// The first installed font that covers Arabic, preferring one that is not
/// `other` so a mixed line really falls back to a second face.
pub fn findArabic(io: anytype, other: ?[]const u8) ?[]const u8 {
    var fallback: ?[]const u8 = null;
    for (arabic) |path| {
        if (!exists(io, path)) continue;
        if (other) |o| if (std.mem.eql(u8, o, path)) {
            fallback = fallback orelse path;
            continue;
        };
        return path;
    }
    return fallback;
}

fn exists(io: anytype, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}
