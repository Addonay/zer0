//! Builds the documentation site: `docs/pages` and `docs/demos` in, a folder of
//! plain HTML out. It fails when a page names a demo, page or type that is not
//! there, and when an option it shows has no comment in the source.
//!
//! Usage: gen <repository> <output>
const std = @import("std");
const html = @import("html.zig");
const Source = @import("source.zig").Source;
const Field = @import("source.zig").Field;
const Writer = std.Io.Writer;

const Page = struct {
    slug: []const u8,
    group: []const u8,
    title: []const u8,
    summary: []const u8,
    body: []const u8,
};

/// Options every part has. A table leaves them out, unless they mean something
/// special there.
const usual = [_][]const u8{ "key", "style" };

const Site = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    repo: std.Io.Dir,
    out: std.Io.Dir,
    source: Source,
    pages: []const Page,
    /// What is wrong, all of it, reported at the end.
    problems: std.ArrayList([]const u8) = .empty,
    /// The page being written, and the way from it to the top.
    current: []const u8 = "",
    up: []const u8 = "",

    fn problem(self: *Site, comptime fmt: []const u8, args: anytype) !void {
        const text = try std.fmt.allocPrint(self.arena, "{s}: " ++ fmt, .{self.current} ++ args);
        for (self.problems.items) |p| if (std.mem.eql(u8, p, text)) return;
        try self.problems.append(self.arena, text);
    }

    fn read(self: *Site, path: []const u8) ![]const u8 {
        return self.repo.readFileAlloc(self.io, path, self.arena, .limited(8 << 20)) catch |err| {
            std.debug.print("{s}: {t}\n", .{ path, err });
            return err;
        };
    }

    fn write(self: *Site, path: []const u8, data: []const u8) !void {
        if (std.fs.path.dirname(path)) |dir| try self.out.createDirPath(self.io, dir);
        try self.out.writeFile(self.io, .{ .sub_path = path, .data = data });
    }

    fn hooks(self: *Site) html.Hooks {
        return .{ .ctx = self, .directive = directive, .link = link };
    }

    /// Links name a page (`button`, `button#options`) or are full addresses.
    fn link(ctx: *anyopaque, to: []const u8) anyerror![]const u8 {
        const self: *Site = @ptrCast(@alignCast(ctx));
        if (std.mem.find(u8, to, "://") != null or to[0] == '#') return to;
        const hash = std.mem.findScalar(u8, to, '#') orelse to.len;
        for (self.pages) |page| {
            if (std.mem.eql(u8, page.slug, to[0..hash])) return std.fmt.allocPrint(self.arena, "{s}docs/{s}/{s}", .{ self.up, page.slug, to[hash..] });
        }
        try self.problem("links to \"{s}\", which is not a page", .{to});
        return to;
    }

    fn directive(ctx: *anyopaque, w: *Writer, text: []const u8) anyerror!void {
        const self: *Site = @ptrCast(@alignCast(ctx));
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        const name = words.next() orelse return;
        const what = words.next() orelse "";
        if (std.mem.eql(u8, name, "demo")) return self.demo(w, what, words.next() orelse "300", true);
        if (std.mem.eql(u8, name, "stage")) return self.demo(w, what, words.next() orelse "300", false);
        if (std.mem.eql(u8, name, "source")) return html.zig(self.arena, w, try self.demoSource(what));
        if (std.mem.eql(u8, name, "options")) return self.options(w, what);
        if (std.mem.eql(u8, name, "methods")) return self.methods(w, what);
        if (std.mem.eql(u8, name, "method")) {
            const m = try self.source.method(what) orelse return self.problem("there is no method {s}", .{what});
            return self.methodRow(w, m);
        }
        if (std.mem.eql(u8, name, "index")) return self.index(w, text["index ".len..]);
        if (std.mem.eql(u8, name, "names")) {
            for (self.pages) |page| {
                if (!isComponent(page)) continue;
                try w.print("<a href=\"{s}docs/{s}/\">{s}</a> ", .{ self.up, page.slug, page.title });
            }
            return;
        }
        try self.problem("unknown directive {s}", .{name});
    }

    fn demoSource(self: *Site, name: []const u8) ![]const u8 {
        return self.read(try std.fmt.allocPrint(self.arena, "docs/demos/{s}.zig", .{name}));
    }

    fn demo(self: *Site, w: *Writer, name: []const u8, height: []const u8, with_source: bool) !void {
        const code = self.demoSource(name) catch return self.problem("there is no demo {s}", .{name});
        const list = try self.read("docs/demos/all.zig");
        if (std.mem.find(u8, list, try std.fmt.allocPrint(self.arena, "\"{s}\"", .{name})) == null) try self.problem("{s} is not in docs/demos/all.zig", .{name});
        const stage = "<div class=\"stage\" data-demo=\"{s}\" style=\"--h:{s}px\"><p class=\"still\">This is a live zer0 app. It needs JavaScript and WebGL2.</p></div>\n";
        if (!with_source) return w.print(stage, .{ name, height });
        try w.writeAll("<figure class=\"demo\">\n");
        try w.print(stage, .{ name, height });
        try w.print("<div class=\"code\"><div class=\"file\">docs/demos/{s}.zig</div><button class=\"copy\" type=\"button\" aria-label=\"Copy\"></button><pre tabindex=\"0\"><code>", .{name});
        try html.zig(self.arena, w, code);
        try w.writeAll("</code></pre><button class=\"more\" type=\"button\" aria-expanded=\"false\">Show code</button></div>\n</figure>\n");
    }

    fn doc(self: *Site, w: *Writer, text: []const u8) !void {
        var md: html.Markdown = .{ .arena = self.arena, .w = w, .hooks = self.hooks() };
        // `Type.member` in comments may hold brackets that are not links.
        try md.render(text);
    }

    fn options(self: *Site, w: *Writer, name: []const u8) !void {
        const found = try self.source.find(name) orelse return self.problem("there is no type {s}", .{name});
        const short = name[if (std.mem.findScalar(u8, name, ':')) |c| c + 1 else 0..];
        try w.print("<div class=\"api\"><div class=\"api-head\"><code>{s}</code><span>{s}</span></div>\n<dl>\n", .{ short, found.file });
        var left_out: std.ArrayList(u8) = .empty;
        for (found.fields, 0..) |field, i| {
            // `x` and `y` share the comment above them: shown with `x`.
            if (sharesComment(found.fields, i)) continue;
            const is_usual = for (usual) |u| {
                if (std.mem.eql(u8, u, field.name)) break true;
            } else false;
            if (field.doc.len == 0) {
                if (is_usual) {
                    try left_out.print(self.arena, "{s}<code>{s}</code>", .{ "", field.name });
                    continue;
                }
                try self.problem("{s}.{s} has no comment in {s}", .{ name, field.name, found.file });
            }
            try w.print("<div><dt><code>{s}</code>", .{field.name});
            for (i + 1..found.fields.len) |j| {
                if (!sharesComment(found.fields, j)) break;
                try w.print("<code>{s}</code>", .{found.fields[j].name});
            }
            if (field.type.len > 0) {
                try w.writeAll("<span class=\"type\">");
                try html.escape(w, try self.plainType(field.type));
                try w.writeAll("</span>");
            }
            if (field.default) |d| {
                try w.writeAll("<span class=\"default\">");
                try html.escape(w, d);
                try w.writeAll("</span>");
            } else if (field.type.len > 0) try w.writeAll("<span class=\"needed\">needed</span>");
            try w.writeAll("</dt><dd>");
            try self.doc(w, field.doc);
            try w.writeAll("</dd></div>\n");
        }
        if (left_out.items.len > 0) {
            const row = "<div><dt>{s}</dt><dd><p>As on <a href=\"{s}docs/layout/#every-part\">every part</a>.</p></dd></div>\n";
            try w.print(row, .{ left_out.items, self.up });
        }
        try w.writeAll("</dl></div>\n");
    }

    /// Types as an app writes them, without the file they come from.
    fn plainType(self: *Site, text: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < text.len) {
            const start = i;
            while (i < text.len and isNameByte(text[i])) i += 1;
            const word = text[start..i];
            const is_file = word.len > 0 and std.ascii.isLower(word[0]) and
                !std.mem.eql(u8, word, "std") and
                i + 1 < text.len and text[i] == '.' and std.ascii.isUpper(text[i + 1]);
            if (is_file) {
                i += 1;
                continue;
            }
            try out.appendSlice(self.arena, if (std.mem.eql(u8, word, "Rgba")) "Color" else word);
            if (i < text.len) {
                try out.append(self.arena, text[i]);
                i += 1;
            }
        }
        return out.items;
    }

    fn isNameByte(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_';
    }

    fn methods(self: *Site, w: *Writer, name: []const u8) !void {
        const found = try self.source.find(name) orelse return self.problem("there is no type {s}", .{name});
        try w.writeAll("<div class=\"api\"><dl>\n");
        for (found.methods) |m| {
            // Public for other files of zer0.
            if (std.mem.startsWith(u8, m.doc, "For zer0 itself")) continue;
            if (m.doc.len == 0) try self.problem("{s}.{s} has no comment in {s}", .{ name, m.name, found.file });
            try self.methodItem(w, m);
        }
        try w.writeAll("</dl></div>\n");
    }

    fn methodRow(self: *Site, w: *Writer, m: @import("source.zig").Method) !void {
        if (m.doc.len == 0) try self.problem("{s} has no comment", .{m.name});
        try w.writeAll("<div class=\"api\"><dl>\n");
        try self.methodItem(w, m);
        try w.writeAll("</dl></div>\n");
    }

    fn methodItem(self: *Site, w: *Writer, m: @import("source.zig").Method) !void {
        try w.writeAll("<div><dt class=\"fn\"><code>");
        try html.zig(self.arena, w, try self.plainType(m.signature));
        try w.writeAll("</code></dt><dd>");
        try self.doc(w, m.doc);
        try w.writeAll("</dd></div>\n");
    }

    /// Cards for every page of a group.
    fn index(self: *Site, w: *Writer, group: []const u8) !void {
        try w.writeAll("<div class=\"cards\">\n");
        for (self.pages) |page| {
            if (!std.mem.eql(u8, page.group, group) or std.mem.eql(u8, page.slug, "widgets")) continue;
            try w.print("<a href=\"{s}docs/{s}/\"><strong>{s}</strong><span>", .{ self.up, page.slug, page.title });
            try html.escape(w, page.summary);
            try w.writeAll("</span></a>\n");
        }
        try w.writeAll("</div>\n");
    }

    fn menu(self: *Site) ![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        var group: []const u8 = "";
        for (self.pages) |page| {
            if (!std.mem.eql(u8, group, page.group)) {
                if (group.len > 0) try w.writeAll("</ul>\n");
                group = page.group;
                try w.print("<h2>{s}</h2>\n<ul>\n", .{group});
            }
            const here = std.mem.eql(u8, page.slug, self.current);
            try w.print("<li><a href=\"{s}docs/{s}/\"{s}>{s}</a></li>\n", .{ self.up, page.slug, if (here) " aria-current=\"page\"" else "", page.title });
        }
        try w.writeAll("</ul>\n");
        return out.written();
    }

    /// Puts values into `<!--name-->` marks.
    fn fill(self: *Site, template: []const u8, values: []const [2][]const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var rest = template;
        while (std.mem.find(u8, rest, "<!--")) |start| {
            const end = std.mem.findPos(u8, rest, start, "-->") orelse break;
            try out.appendSlice(self.arena, rest[0..start]);
            const name = rest[start + 4 .. end];
            for (values) |v| {
                if (std.mem.eql(u8, v[0], name)) break try out.appendSlice(self.arena, v[1]);
            } else {
                var part: Writer.Allocating = .init(self.arena);
                try directive(self, &part.writer, name);
                try out.appendSlice(self.arena, part.written());
            }
            rest = rest[end + 3 ..];
        }
        try out.appendSlice(self.arena, rest);
        return out.items;
    }

    fn writePage(self: *Site, i: usize, template: []const u8) !void {
        const p = self.pages[i];
        self.current = p.slug;
        self.up = "../../";

        var body: Writer.Allocating = .init(self.arena);
        var md: html.Markdown = .{ .arena = self.arena, .w = &body.writer, .hooks = self.hooks() };
        try md.render(p.body);

        var toc: Writer.Allocating = .init(self.arena);
        for (md.headings.items) |h| {
            if (h.level > 3) continue;
            try toc.writer.print("<li class=\"h{d}\"><a href=\"#{s}\">", .{ h.level, h.id });
            try html.escape(&toc.writer, try std.mem.replaceOwned(u8, self.arena, h.text, "`", ""));
            try toc.writer.writeAll("</a></li>\n");
        }
        var turn: Writer.Allocating = .init(self.arena);
        if (i > 0) try turn.writer.print("<a rel=\"prev\" href=\"../{s}/\"><span>Before</span>{s}</a>", .{ self.pages[i - 1].slug, self.pages[i - 1].title });
        if (i + 1 < self.pages.len) try turn.writer.print("<a rel=\"next\" href=\"../{s}/\"><span>Next</span>{s}</a>", .{ self.pages[i + 1].slug, self.pages[i + 1].title });

        var summary: Writer.Allocating = .init(self.arena);
        try html.escape(&summary.writer, p.summary);
        try self.write(try std.fmt.allocPrint(self.arena, "docs/{s}/index.html", .{p.slug}), try self.fill(template, &.{
            .{ "title", p.title },
            .{ "summary", summary.written() },
            .{ "group", p.group },
            .{ "menu", try self.menu() },
            .{ "body", body.written() },
            .{ "toc", toc.written() },
            .{ "turn", turn.written() },
            .{ "up", self.up },
        }));
        try self.write(try std.fmt.allocPrint(self.arena, "docs/{s}/index.md", .{p.slug}), try self.markdown(p));
    }

    /// The page as Markdown, for agents and `curl`: demos as their source, option
    /// tables as lists.
    fn markdown(self: *Site, p: Page) ![]const u8 {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        try w.print("# {s}\n\n{s}\n\n", .{ p.title, p.summary });
        var lines = std.mem.splitScalar(u8, p.body, '\n');
        while (lines.next()) |line| {
            if (!std.mem.startsWith(u8, line, "{{")) {
                try w.print("{s}\n", .{line});
                continue;
            }
            var words = std.mem.tokenizeAny(u8, line, "{} ");
            const name = words.next().?;
            const what = words.next() orelse continue;
            if (std.mem.eql(u8, name, "demo")) {
                try w.print("```zig\n{s}```\n", .{self.demoSource(what) catch continue});
            } else if (std.mem.eql(u8, name, "options")) {
                const found = try self.source.find(what) orelse continue;
                try w.print("`{s}` ({s}):\n\n", .{ what, found.file });
                for (found.fields) |f| {
                    try w.print("- `{s}: {s}{s}{s}`", .{ f.name, try self.plainType(f.type), if (f.default != null) " = " else "", f.default orelse "" });
                    if (f.doc.len > 0) try w.print(" {s}", .{try std.mem.replaceOwned(u8, self.arena, f.doc, "\n", " ")});
                    try w.writeByte('\n');
                }
            } else if (std.mem.eql(u8, name, "methods")) {
                const found = try self.source.find(what) orelse continue;
                for (found.methods) |m| try w.print("- `{s}` {s}\n", .{ m.signature, try std.mem.replaceOwned(u8, self.arena, m.doc, "\n", " ") });
            } else if (std.mem.eql(u8, name, "method")) {
                const m = try self.source.method(what) orelse continue;
                try w.print("- `{s}` {s}\n", .{ m.signature, try std.mem.replaceOwned(u8, self.arena, m.doc, "\n", " ") });
            } else if (std.mem.eql(u8, name, "index")) {
                const group = std.mem.trim(u8, line["{{index ".len..], "} ");
                for (self.pages) |q| if (std.mem.eql(u8, q.group, group)) try w.print("- [{s}](../{s}/index.md): {s}\n", .{ q.title, q.slug, q.summary });
            }
        }
        return out.written();
    }

    fn search(self: *Site) !void {
        var out: Writer.Allocating = .init(self.arena);
        var json: std.json.Stringify = .{ .writer = &out.writer };
        try json.beginArray();
        for (self.pages) |p| {
            var headings: std.ArrayList([2][]const u8) = .empty;
            var text: std.ArrayList(u8) = .empty;
            var lines = std.mem.splitScalar(u8, p.body, '\n');
            var in_code = false;
            while (lines.next()) |line| {
                if (std.mem.startsWith(u8, line, "```")) in_code = !in_code;
                if (std.mem.startsWith(u8, line, "{{options ")) {
                    // Options can be looked up by name.
                    const found = try self.source.find(std.mem.trim(u8, line["{{options ".len..], "} ")) orelse continue;
                    for (found.fields) |f| try text.print(self.arena, "{s} ", .{f.name});
                }
                if (in_code or line.len == 0 or line[0] == '`' or line[0] == '{') continue;
                if (line[0] == '#') {
                    const title = std.mem.trim(u8, line, "# ");
                    try headings.append(self.arena, .{ title, try html.slug(self.arena, title) });
                } else try text.print(self.arena, "{s} ", .{line});
            }
            try json.write(.{ .title = p.title, .slug = p.slug, .group = p.group, .summary = p.summary, .headings = headings.items, .text = text.items });
        }
        try json.endArray();
        try self.write("search.json", out.written());
    }

    fn llms(self: *Site) !void {
        var out: Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        try w.writeAll(
            \\# zer0
            \\
            \\> A retained UI library for native Linux desktop apps, written in Zig 0.17.1. An app is a struct with a `view` that returns a tree of nodes, and functions that change its fields.
            \\
            \\Every page has a Markdown copy, listed here. Demos in it are complete programs. The same descriptions are `///` comments in the source: `src/design` holds the API, `src/design/ui.zig` the parts a view is made of.
            \\
        );
        var group: []const u8 = "";
        for (self.pages) |p| {
            if (!std.mem.eql(u8, group, p.group)) {
                group = p.group;
                try w.print("\n## {s}\n\n", .{group});
            }
            try w.print("- [{s}](docs/{s}/index.md): {s}\n", .{ p.title, p.slug, p.summary });
        }
        try self.write("llms.txt", out.written());
    }
};

/// Whether a field has no comment and stands under one of the same type that
/// does, or that shares one too.
fn sharesComment(fields: []const Field, i: usize) bool {
    if (i == 0 or fields[i].doc.len > 0) return false;
    for (usual) |u| if (std.mem.eql(u8, u, fields[i].name)) return false;
    if (!std.mem.eql(u8, fields[i].type, fields[i - 1].type)) return false;
    return fields[i - 1].doc.len > 0 or sharesComment(fields, i - 1);
}

/// The groups of `nav.txt` before "Widgets" are the guide.
fn isComponent(page: Page) bool {
    for ([_][]const u8{ "Start", "Guide", "Reference" }) |g| if (std.mem.eql(u8, page.group, g)) return false;
    return true;
}

fn loadPages(arena: std.mem.Allocator, io: std.Io, repo: std.Io.Dir) ![]const Page {
    var pages: std.ArrayList(Page) = .empty;
    var group: []const u8 = "";
    var lines = std.mem.tokenizeScalar(u8, try repo.readFileAlloc(io, "docs/pages/nav.txt", arena, .limited(1 << 20)), '\n');
    while (lines.next()) |line| {
        if (line[0] == '#') {
            group = std.mem.trim(u8, line, "# ");
            continue;
        }
        const path = try std.fmt.allocPrint(arena, "docs/pages/{s}.md", .{line});
        const text = repo.readFileAlloc(io, path, arena, .limited(1 << 20)) catch |err| {
            std.debug.print("{s}, from docs/pages/nav.txt: {t}\n", .{ path, err });
            return err;
        };
        const end = std.mem.find(u8, text, "\n---\n") orelse {
            std.debug.print("{s} does not start with title, summary and ---\n", .{path});
            return error.NoFrontMatter;
        };
        var page: Page = .{ .slug = line, .group = group, .title = line, .summary = "", .body = text[end + 5 ..] };
        var front = std.mem.splitScalar(u8, text[0..end], '\n');
        while (front.next()) |entry| {
            if (std.mem.cutPrefix(u8, entry, "title: ")) |t| page.title = t;
            if (std.mem.cutPrefix(u8, entry, "summary: ")) |s| page.summary = s;
        }
        try pages.append(arena, page);
    }
    return pages.items;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const repo = try std.Io.Dir.cwd().openDir(io, args[1], .{ .iterate = true });
    try std.Io.Dir.cwd().createDirPath(io, args[2]);

    var files: std.ArrayList([]const u8) = .empty;
    var walker = try repo.walk(arena);
    while (try walker.next(io)) |entry| {
        if (entry.kind == .file and std.mem.startsWith(u8, entry.path, "src/") and std.mem.endsWith(u8, entry.path, ".zig")) try files.append(arena, try arena.dupe(u8, entry.path));
    }
    try files.append(arena, "build.zig");
    // The same order everywhere, and the API before the engine under it: a name
    // that both have means the one apps use.
    std.mem.sort([]const u8, files.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            const a_api = std.mem.startsWith(u8, a, "src/design/");
            const b_api = std.mem.startsWith(u8, b, "src/design/");
            if (a_api != b_api) return a_api;
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    var site: Site = .{
        .arena = arena,
        .io = io,
        .repo = repo,
        .out = try std.Io.Dir.cwd().openDir(io, args[2], .{}),
        .source = try .load(arena, io, repo, files.items),
        .pages = try loadPages(arena, io, repo),
    };

    const template = try site.read("docs/pages/page.html");
    for (0..site.pages.len) |i| try site.writePage(i, template);
    site.current = "index";
    site.up = "";
    try site.write("index.html", try site.fill(try site.read("docs/pages/index.html"), &.{}));
    try site.search();
    try site.llms();

    if (site.problems.items.len > 0) {
        for (site.problems.items) |p| std.debug.print("{s}\n", .{p});
        std.process.exit(1);
    }
}
