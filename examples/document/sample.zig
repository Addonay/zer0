//! A long document made up from a seed, the same for the same seed: English,
//! Hebrew and Arabic, combining marks, tabs, and now and then a very long
//! paragraph.
const std = @import("std");

const List = std.ArrayList(u8);

const english = [_][]const u8{
    "the",     "light",   "river",  "paper",   "window",   "quiet",    "margin",    "design", "layout",
    "text",    "editor",  "caret",  "line",    "column",   "word",     "measure",   "bright", "garden",
    "signal",  "harbour", "ferry",  "lantern", "notebook", "sentence", "paragraph", "system", "screen",
    "memory",  "frame",   "pixel",  "table",   "list",     "menu",     "open",      "save",   "find",
    "replace", "scroll",  "select",
};
const hebrew = [_][]const u8{
    "שלום",
    "עולם",
    "מסמך",
    "שורה",
    "טקסט",
    "עורך",
    "קובץ",
    "חיפוש",
    "הדפסה",
    "זמן",
    "אור",
    "מים",
    "ספר",
    "דף",
};
const arabic = [_][]const u8{
    "مرحبا",
    "العالم",
    "مستند",
    "سطر",
    "نص",
    "محرر",
    "ملف",
    "بحث",
    "طباعة",
    "وقت",
    "ضوء",
    "ماء",
    "كتاب",
    "صفحة",
};
/// Letters with their marks apart, so a word has more code points than letters.
const accented = [_][]const u8{
    "cafe\u{301}",   "nai\u{308}ve", "re\u{301}sume\u{301}", "a\u{30a}ngstro\u{308}m",
    "pin\u{303}ata", "o\u{302}tel",  "e\u{301}clair",
};

/// Exactly `lines` lines with `\n` between them.
pub fn generate(gpa: std.mem.Allocator, out: *List, lines: usize, seed: u64) !void {
    var writer: Writer = .{ .gpa = gpa, .out = out, .random = .init(seed) };
    for (0..lines) |i| {
        if (i > 0) try out.append(gpa, '\n');
        try writer.line(i);
    }
}

const Writer = struct {
    gpa: std.mem.Allocator,
    out: *List,
    random: std.Random.SplitMix64,

    fn below(self: *Writer, n: usize) usize {
        return @intCast(self.random.next() % n);
    }

    fn line(self: *Writer, index: usize) !void {
        if (index % 200 == 0) {
            try self.out.print(self.gpa, "# Section {d}: ", .{index / 200 + 1});
            return self.sentence(&english, 1, 3);
        }
        if (index % 997 == 500) return self.paragraph();
        switch (self.below(100)) {
            0...2 => {},
            3...54 => try self.sentence(&english, 5, 12),
            55...64 => try self.sentence(&hebrew, 4, 9),
            65...74 => try self.sentence(&arabic, 4, 9),
            75...81 => {
                try self.sentence(&english, 3, 6);
                try self.out.append(self.gpa, ' ');
                try self.sentence(&hebrew, 2, 4);
                try self.out.print(self.gpa, "\t{d}", .{self.below(100_000)});
            },
            82...89 => try self.sentence(&accented, 4, 9),
            else => {
                try self.out.append(self.gpa, '\t');
                try self.sentence(&english, 4, 10);
            },
        }
    }

    fn paragraph(self: *Writer) !void {
        for (0..24) |i| {
            if (i > 0) try self.out.append(self.gpa, ' ');
            switch (self.below(4)) {
                0 => try self.sentence(&hebrew, 4, 9),
                1 => try self.sentence(&arabic, 4, 9),
                2 => try self.sentence(&accented, 4, 9),
                else => try self.sentence(&english, 8, 16),
            }
        }
    }

    fn sentence(self: *Writer, words: []const []const u8, min: usize, max: usize) !void {
        for (0..min + self.below(max - min + 1)) |i| {
            if (i > 0) try self.out.append(self.gpa, ' ');
            try self.out.appendSlice(self.gpa, words[self.below(words.len)]);
            if (self.below(12) == 0) try self.out.append(self.gpa, ',');
        }
        try self.out.append(self.gpa, '.');
    }
};
