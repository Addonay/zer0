//! Where common Linux distributions install the UI fonts zer0 prefers.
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
};
