//! Text to HTML: escaping, Zig highlighting, and the part of Markdown the pages
//! use.
const std = @import("std");
const Writer = std.Io.Writer;

pub fn escape(w: *Writer, text: []const u8) !void {
    for (text) |c| switch (c) {
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '&' => try w.writeAll("&amp;"),
        '"' => try w.writeAll("&quot;"),
        else => try w.writeByte(c),
    };
}

/// Zig source, coloured by the compiler's own tokeniser. Each line is a
/// `<span class="l">`, so that the page can point at some of them.
pub fn zig(arena: std.mem.Allocator, w: *Writer, source: []const u8) !void {
    const text = try arena.dupeSentinel(u8, std.mem.trimEnd(u8, source, "\n"), 0);
    var tokens: std.zig.Tokenizer = .init(text);
    var at: usize = 0;
    var before: std.zig.Token.Tag = .invalid;
    try w.writeAll("<span class=\"l\">");
    while (true) {
        const token = tokens.next();
        // Comments are what the tokeniser leaves out.
        try colored(w, if (std.mem.trim(u8, text[at..token.loc.start], " \n\t").len > 0) "c" else "", text[at..token.loc.start]);
        if (token.tag == .eof) break;
        const word = text[token.loc.start..token.loc.end];
        const class = switch (token.tag) {
            .string_literal, .multiline_string_literal_line, .char_literal => "s",
            .number_literal => "n",
            .doc_comment, .container_doc_comment => "c",
            .builtin => "b",
            .identifier => blk: {
                if (std.mem.eql(u8, word, "true") or std.mem.eql(u8, word, "false") or std.mem.eql(u8, word, "null") or std.mem.eql(u8, word, "undefined")) break :blk "n";
                if (text[token.loc.end] == '(') break :blk "f";
                if (std.ascii.isUpper(word[0]) or std.zig.primitives.isPrimitive(word)) break :blk "t";
                break :blk if (before == .period) "m" else "";
            },
            else => if (token.tag.lexeme()) |lexeme| (if (std.ascii.isAlphabetic(lexeme[0])) "k" else "p") else "",
        };
        try colored(w, class, word);
        before = token.tag;
        at = token.loc.end;
    }
    try w.writeAll("</span>");
}

fn colored(w: *Writer, class: []const u8, text: []const u8) !void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try w.writeAll("</span>\n<span class=\"l\">");
        first = false;
        if (line.len == 0) continue;
        if (class.len > 0) try w.print("<i class={s}>", .{class});
        try escape(w, line);
        if (class.len > 0) try w.writeAll("</i>");
    }
}

pub fn slug(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |c| {
        if (std.ascii.isAlphanumeric(c)) {
            try out.append(arena, std.ascii.toLower(c));
        } else if (out.items.len > 0 and out.getLast() != '-') try out.append(arena, '-');
    }
    return std.mem.trim(u8, out.items, "-");
}

/// Handles `{{name arguments}}` lines and says where links go.
pub const Hooks = struct {
    ctx: *anyopaque,
    directive: *const fn (*anyopaque, *Writer, []const u8) anyerror!void,
    link: *const fn (*anyopaque, []const u8) anyerror![]const u8,
};

pub const Heading = struct { level: usize, text: []const u8, id: []const u8 };

pub const Markdown = struct {
    arena: std.mem.Allocator,
    w: *Writer,
    hooks: Hooks,
    headings: std.ArrayList(Heading) = .empty,

    pub fn render(self: *Markdown, text: []const u8) anyerror!void {
        const w = self.w;
        var it = std.mem.splitScalar(u8, text, '\n');
        while (it.next()) |line| {
            if (std.mem.trim(u8, line, " ").len == 0) continue;
            if (std.mem.startsWith(u8, line, "```")) {
                const language = line[3..];
                var body: std.ArrayList(u8) = .empty;
                while (it.next()) |code| {
                    if (std.mem.startsWith(u8, code, "```")) break;
                    try body.appendSlice(self.arena, code);
                    try body.append(self.arena, '\n');
                }
                try w.writeAll("<div class=\"code\"><button class=\"copy\" type=\"button\" aria-label=\"Copy\"></button><pre tabindex=\"0\"><code>");
                if (std.mem.eql(u8, language, "zig")) try zig(self.arena, w, body.items) else try escape(w, std.mem.trimEnd(u8, body.items, "\n"));
                try w.writeAll("</code></pre></div>\n");
            } else if (std.mem.startsWith(u8, line, "{{")) {
                const end = std.mem.find(u8, line, "}}") orelse return error.DirectiveNotClosed;
                try self.hooks.directive(self.hooks.ctx, w, line[2..end]);
            } else if (line[0] == '#') {
                const level = std.mem.findNone(u8, line, "#").?;
                const title = std.mem.trim(u8, line[level..], " ");
                const id = try slug(self.arena, title);
                try self.headings.append(self.arena, .{ .level = level, .text = title, .id = id });
                try w.print("<h{d} id=\"{s}\"><a href=\"#{s}\">", .{ level, id, id });
                try self.inlines(title);
                try w.print("</a></h{d}>\n", .{level});
            } else if (std.mem.startsWith(u8, line, "- ") or std.mem.startsWith(u8, line, "1. ")) {
                const mark: []const u8 = if (line[0] == '-') "- " else "1. ";
                const tag = if (line[0] == '-') "ul" else "ol";
                try w.print("<{s}>\n<li>", .{tag});
                var item: std.ArrayList(u8) = .empty;
                try item.appendSlice(self.arena, line[mark.len..]);
                while (it.peek()) |next| {
                    if (std.mem.startsWith(u8, next, mark)) {
                        try self.inlines(item.items);
                        try w.writeAll("</li>\n<li>");
                        item.clearRetainingCapacity();
                        try item.appendSlice(self.arena, next[mark.len..]);
                    } else if (std.mem.startsWith(u8, next, "  ")) {
                        try item.print(self.arena, " {s}", .{std.mem.trim(u8, next, " ")});
                    } else break;
                    _ = it.next();
                }
                try self.inlines(item.items);
                try w.print("</li>\n</{s}>\n", .{tag});
            } else if (line[0] == '|') {
                try w.writeAll("<div class=\"wide\"><table><thead>");
                try self.row(line, "th");
                try w.writeAll("</thead><tbody>");
                _ = it.next(); // The line of dashes.
                while (it.peek()) |next| {
                    if (next.len == 0 or next[0] != '|') break;
                    try self.row(it.next().?, "td");
                }
                try w.writeAll("</tbody></table></div>\n");
            } else {
                const quote = std.mem.startsWith(u8, line, "> ");
                var body: std.ArrayList(u8) = .empty;
                try body.appendSlice(self.arena, if (quote) line[2..] else line);
                while (it.peek()) |next| {
                    if (next.len == 0 or std.mem.startsWith(u8, next, "```") or std.mem.startsWith(u8, next, "{{") or std.mem.startsWith(u8, next, "- ")) break;
                    try body.print(self.arena, " {s}", .{if (quote and std.mem.startsWith(u8, next, "> ")) next[2..] else next});
                    _ = it.next();
                }
                try w.writeAll(if (quote) "<p class=\"note\">" else "<p>");
                try self.inlines(body.items);
                try w.writeAll("</p>\n");
            }
        }
    }

    fn row(self: *Markdown, line: []const u8, tag: []const u8) !void {
        try self.w.writeAll("<tr>");
        var cells = std.mem.splitScalar(u8, std.mem.trim(u8, line, " |"), '|');
        while (cells.next()) |cell| {
            try self.w.print("<{s}>", .{tag});
            try self.inlines(std.mem.trim(u8, cell, " "));
            try self.w.print("</{s}>", .{tag});
        }
        try self.w.writeAll("</tr>");
    }

    /// `code`, **strong**, *emphasis* and [links](to).
    pub fn inlines(self: *Markdown, text: []const u8) anyerror!void {
        const w = self.w;
        var i: usize = 0;
        while (i < text.len) {
            const rest = text[i..];
            if (rest[0] == '`') {
                if (std.mem.findScalarPos(u8, rest, 1, '`')) |end| {
                    try w.writeAll("<code>");
                    try escape(w, rest[1..end]);
                    try w.writeAll("</code>");
                    i += end + 1;
                    continue;
                }
            } else if (std.mem.startsWith(u8, rest, "**")) {
                if (std.mem.findPos(u8, rest, 2, "**")) |end| {
                    try w.writeAll("<strong>");
                    try self.inlines(rest[2..end]);
                    try w.writeAll("</strong>");
                    i += end + 2;
                    continue;
                }
            } else if (rest[0] == '*' and rest.len > 1 and rest[1] != ' ') {
                if (std.mem.findScalarPos(u8, rest, 1, '*')) |end| {
                    try w.writeAll("<em>");
                    try self.inlines(rest[1..end]);
                    try w.writeAll("</em>");
                    i += end + 1;
                    continue;
                }
            } else if (rest[0] == '[') {
                if (std.mem.find(u8, rest, "](")) |middle| if (std.mem.findScalarPos(u8, rest, middle, ')')) |end| {
                    try w.print("<a href=\"{s}\">", .{try self.hooks.link(self.hooks.ctx, rest[middle + 2 .. end])});
                    try self.inlines(rest[1..middle]);
                    try w.writeAll("</a>");
                    i += end + 1;
                    continue;
                };
            }
            try escape(w, rest[0..1]);
            i += 1;
        }
    }
};
