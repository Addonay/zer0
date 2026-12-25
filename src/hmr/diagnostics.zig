//! Structured Zig compiler & HMR runtime diagnostic parser + source code-frame
//! extractor powering zer0's Next.js-style Error Overlay.
//!
//! Parses multi-error Zig compiler stderr (`file.zig:line:col: error: ...`,
//! `note: ...`, `referenced by:`, `N reference(s) hidden`, caret lines `^~~~`),
//! reads real surrounding context lines from disk, detects the enclosing `fn`
//! name (`file.zig (line:col) @ fnName`), classifies stdlib/internal frames as
//! ignore-listed, and formats clean Markdown reports for clipboard copy.
const std = @import("std");

pub const DiagnosticKind = enum(u8) {
    build_error,
    reload_error,
    runtime_error,
    shader_error,

    pub fn badgeLabel(self: DiagnosticKind) []const u8 {
        return switch (self) {
            .build_error => "Build Error",
            .reload_error => "Reload Error",
            .runtime_error => "Runtime Error",
            .shader_error => "Shader Error",
        };
    }
};

pub const CodeLine = struct {
    line_number: u32,
    text: []u8,
    is_errored: bool = false,
};

pub const StackNote = struct {
    title: []u8,
    file: []u8,
    line: u32 = 0,
    col: u32 = 0,
    is_ignored: bool = false,
};

pub const HmrDiagnostic = struct {
    kind: DiagnosticKind,
    environment: []u8,
    message: []u8,
    file: []u8,
    symbol: []u8,
    line: u32 = 0,
    col: u32 = 0,
    code_dedent: u32 = 0,
    caret_len: u32 = 1,
    code_lines: std.ArrayList(CodeLine) = .empty,
    notes: std.ArrayList(StackNote) = .empty,
    hidden_ref_count: u32 = 0,
    raw_snippet: []u8,

    pub fn deinit(self: *HmrDiagnostic, allocator: std.mem.Allocator) void {
        allocator.free(self.environment);
        allocator.free(self.message);
        allocator.free(self.file);
        allocator.free(self.symbol);
        allocator.free(self.raw_snippet);
        for (self.code_lines.items) |cl| allocator.free(cl.text);
        self.code_lines.deinit(allocator);
        for (self.notes.items) |n| {
            allocator.free(n.title);
            allocator.free(n.file);
        }
        self.notes.deinit(allocator);
    }

    pub fn ignoredCount(self: *const HmrDiagnostic) usize {
        var c: usize = self.hidden_ref_count;
        for (self.notes.items) |n| {
            if (n.is_ignored) c += 1;
        }
        return c;
    }

    pub fn visibleCount(self: *const HmrDiagnostic) usize {
        var c: usize = 0;
        for (self.notes.items) |n| {
            if (!n.is_ignored) c += 1;
        }
        return c;
    }

    pub fn totalFrameCount(self: *const HmrDiagnostic) usize {
        return self.notes.items.len + self.hidden_ref_count;
    }

    /// Format a clean Markdown diagnostic report for Copy-to-Clipboard.
    pub fn formatForClipboard(self: *const HmrDiagnostic, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);

        var line_buf: [256]u8 = undefined;
        try out.appendSlice(allocator, "## Error Type\n");
        try out.appendSlice(allocator, self.kind.badgeLabel());
        if (self.environment.len > 0) {
            try out.appendSlice(allocator, " (");
            try out.appendSlice(allocator, self.environment);
            try out.appendSlice(allocator, ")");
        }
        try out.appendSlice(allocator, "\n\n## Error Message\n");
        try out.appendSlice(allocator, self.message);
        try out.appendSlice(allocator, "\n");

        if (self.file.len > 0) {
            try out.appendSlice(allocator, "\n## Source\n");
            const loc = std.fmt.bufPrint(&line_buf, "{s} ({d}:{d})", .{ self.file, self.line, self.col }) catch self.file;
            try out.appendSlice(allocator, loc);
            if (self.symbol.len > 0) {
                try out.appendSlice(allocator, " @ ");
                try out.appendSlice(allocator, self.symbol);
            }
            try out.appendSlice(allocator, "\n");
        }

        if (self.code_lines.items.len > 0) {
            try out.appendSlice(allocator, "\n```zig\n");
            for (self.code_lines.items) |cl| {
                const pfx = std.fmt.bufPrint(&line_buf, "{s} {d:>4} | ", .{ if (cl.is_errored) ">" else " ", cl.line_number }) catch " | ";
                try out.appendSlice(allocator, pfx);
                try out.appendSlice(allocator, cl.text);
                try out.append(allocator, '\n');
            }
            try out.appendSlice(allocator, "```\n");
        }

        if (self.notes.items.len > 0) {
            try out.appendSlice(allocator, "\n## Notes & Call Stack\n");
            for (self.notes.items) |n| {
                const row = std.fmt.bufPrint(&line_buf, "- {s} — {s} ({d}:{d})\n", .{ n.title, n.file, n.line, n.col }) catch continue;
                try out.appendSlice(allocator, row);
            }
        }
        return out.toOwnedSlice(allocator);
    }
};

pub const DiagnosticList = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(HmrDiagnostic) = .empty,

    pub fn init(allocator: std.mem.Allocator) DiagnosticList {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DiagnosticList) void {
        self.clear();
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *DiagnosticList) void {
        for (self.items.items) |*d| d.deinit(self.allocator);
        self.items.clearRetainingCapacity();
    }

    pub fn count(self: *const DiagnosticList) usize {
        return self.items.items.len;
    }

    pub fn setSimple(
        self: *DiagnosticList,
        kind: DiagnosticKind,
        environment: []const u8,
        message: []const u8,
    ) !void {
        self.clear();
        try self.items.append(self.allocator, .{
            .kind = kind,
            .environment = try self.allocator.dupe(u8, environment),
            .message = try self.allocator.dupe(u8, std.mem.trim(u8, message, " \t\r\n")),
            .file = try self.allocator.dupe(u8, ""),
            .symbol = try self.allocator.dupe(u8, ""),
            .raw_snippet = try self.allocator.dupe(u8, message),
        });
    }

    /// Parse Zig compiler stderr (stripping ANSI escapes) into 1 or more structured
    /// `HmrDiagnostic` entries with real disk code frames, caret spans, and notes.
    pub fn parseZigStderr(
        self: *DiagnosticList,
        raw_stderr: []const u8,
        kind: DiagnosticKind,
        environment: []const u8,
    ) !void {
        self.clear();

        const clean = try stripAnsi(self.allocator, raw_stderr);
        defer self.allocator.free(clean);

        var line_list: std.ArrayList([]const u8) = .empty;
        defer line_list.deinit(self.allocator);
        var lit = std.mem.splitScalar(u8, clean, '\n');
        while (lit.next()) |raw_l| {
            const l = std.mem.trimEnd(u8, raw_l, "\r");
            try line_list.append(self.allocator, l);
        }

        var in_ref_by = false;
        var i: usize = 0;
        while (i < line_list.items.len) : (i += 1) {
            const l = line_list.items[i];
            if (l.len == 0) continue;

            // Stop before verbose `failed command:` / `Build Summary:` trailers.
            if (std.mem.startsWith(u8, l, "failed command:") or std.mem.startsWith(u8, l, "Build Summary:")) {
                in_ref_by = false;
                continue;
            }
            if (std.mem.eql(u8, std.mem.trim(u8, l, " \t"), "referenced by:")) {
                in_ref_by = true;
                continue;
            }

            // Handle `referenced by:` frames: `    symbol: path/file.zig:line:col`
            // or `    N reference(s) hidden; ...`
            if (in_ref_by and self.items.items.len > 0) {
                const trimmed = std.mem.trim(u8, l, " \t");
                if (std.mem.indexOf(u8, trimmed, "reference(s) hidden")) |_| {
                    const cur = &self.items.items[self.items.items.len - 1];
                    if (parseLeadingUint(trimmed)) |n_hidden| {
                        cur.hidden_ref_count +|= n_hidden;
                    }
                    in_ref_by = false;
                    continue;
                }
                if (parseRefFrame(trimmed)) |rf| {
                    const cur = &self.items.items[self.items.items.len - 1];
                    if (cur.symbol.len == 0 and !isIgnoredPath(rf.file)) {
                        self.allocator.free(cur.symbol);
                        cur.symbol = try self.allocator.dupe(u8, rf.symbol);
                    }
                    try cur.notes.append(self.allocator, .{
                        .title = try self.allocator.dupe(u8, rf.symbol),
                        .file = try self.allocator.dupe(u8, rf.file),
                        .line = rf.line,
                        .col = rf.col,
                        .is_ignored = isIgnoredPath(rf.file),
                    });
                    continue;
                }
                in_ref_by = false;
            }

            // Primary error or note line: `path/file.zig:line:col: error: msg` or `note: msg`
            if (parseLocHeader(l)) |hdr| {
                if (hdr.is_error) {
                    in_ref_by = false;
                    var fallback_code: ?[]const u8 = null;
                    var caret_len: u32 = 1;
                    // Look ahead up to 2 lines for Zig's echoed source line + caret `^~~~` line.
                    if (i + 1 < line_list.items.len) {
                        const next1 = line_list.items[i + 1];
                        if (!looksLikeHeader(next1) and !std.mem.startsWith(u8, next1, "referenced by:") and next1.len > 0) {
                            fallback_code = next1;
                            if (i + 2 < line_list.items.len) {
                                const next2 = line_list.items[i + 2];
                                if (extractCaretSpan(next2)) |span| {
                                    caret_len = span;
                                    i += 2;
                                } else {
                                    i += 1;
                                }
                            } else {
                                i += 1;
                            }
                        }
                    }

                    var diag: HmrDiagnostic = .{
                        .kind = kind,
                        .environment = try self.allocator.dupe(u8, environment),
                        .message = try self.allocator.dupe(u8, hdr.message),
                        .file = try self.allocator.dupe(u8, hdr.file),
                        .symbol = try self.allocator.dupe(u8, ""),
                        .line = hdr.line,
                        .col = hdr.col,
                        .caret_len = @max(1, caret_len),
                        .raw_snippet = try self.allocator.dupe(u8, clean),
                    };
                    errdefer diag.deinit(self.allocator);

                    try populateCodeFrame(self.allocator, &diag, fallback_code);
                    try self.items.append(self.allocator, diag);
                    continue;
                } else if (self.items.items.len > 0) {
                    // `note:` attached to the latest diagnostic.
                    const cur = &self.items.items[self.items.items.len - 1];
                    try cur.notes.append(self.allocator, .{
                        .title = try self.allocator.dupe(u8, hdr.message),
                        .file = try self.allocator.dupe(u8, hdr.file),
                        .line = hdr.line,
                        .col = hdr.col,
                        .is_ignored = isIgnoredPath(hdr.file),
                    });
                    // Skip echoed source + caret lines belonging to the note.
                    if (i + 2 < line_list.items.len and extractCaretSpan(line_list.items[i + 2]) != null) {
                        i += 2;
                    }
                    continue;
                }
            }
        }

        // Fallback if stderr did not contain standard `file:line:col: error:` lines.
        if (self.items.items.len == 0) {
            const summary = extractFallbackMessage(clean);
            try self.setSimple(kind, environment, summary);
        }
    }
};

const LocHeader = struct {
    file: []const u8,
    line: u32,
    col: u32,
    is_error: bool,
    message: []const u8,
};

fn parseLocHeader(line: []const u8) ?LocHeader {
    const err_marker = ": error: ";
    const note_marker = ": note: ";
    var is_err = false;
    var marker_pos: usize = 0;
    var msg_start: usize = 0;

    if (std.mem.indexOf(u8, line, err_marker)) |pos| {
        is_err = true;
        marker_pos = pos;
        msg_start = pos + err_marker.len;
    } else if (std.mem.indexOf(u8, line, note_marker)) |pos| {
        is_err = false;
        marker_pos = pos;
        msg_start = pos + note_marker.len;
    } else return null;

    const prefix = line[0..marker_pos];
    // Expect `<file>:<line>:<col>`
    const last_colon = std.mem.lastIndexOfScalar(u8, prefix, ':') orelse return null;
    const col = std.fmt.parseInt(u32, prefix[last_colon + 1 ..], 10) catch return null;
    const before_col = prefix[0..last_colon];
    const prev_colon = std.mem.lastIndexOfScalar(u8, before_col, ':') orelse return null;
    const line_no = std.fmt.parseInt(u32, before_col[prev_colon + 1 ..], 10) catch return null;
    const file = std.mem.trim(u8, before_col[0..prev_colon], " \t");
    if (file.len == 0) return null;

    return .{
        .file = file,
        .line = line_no,
        .col = col,
        .is_error = is_err,
        .message = std.mem.trim(u8, line[msg_start..], " \t"),
    };
}

const RefFrame = struct {
    symbol: []const u8,
    file: []const u8,
    line: u32,
    col: u32,
};

fn parseRefFrame(trimmed: []const u8) ?RefFrame {
    const sep = std.mem.indexOf(u8, trimmed, ": ") orelse return null;
    const sym = std.mem.trim(u8, trimmed[0..sep], " \t");
    if (sym.len == 0) return null;
    const rest = trimmed[sep + 2 ..];
    const last_colon = std.mem.lastIndexOfScalar(u8, rest, ':') orelse return null;
    const col = std.fmt.parseInt(u32, rest[last_colon + 1 ..], 10) catch return null;
    const before_col = rest[0..last_colon];
    const prev_colon = std.mem.lastIndexOfScalar(u8, before_col, ':') orelse return null;
    const line_no = std.fmt.parseInt(u32, before_col[prev_colon + 1 ..], 10) catch return null;
    const file = std.mem.trim(u8, before_col[0..prev_colon], " \t");
    if (file.len == 0) return null;
    return .{ .symbol = sym, .file = file, .line = line_no, .col = col };
}

fn looksLikeHeader(line: []const u8) bool {
    return parseLocHeader(line) != null or std.mem.startsWith(u8, line, "error: ");
}

fn extractCaretSpan(line: []const u8) ?u32 {
    const caret = std.mem.indexOfScalar(u8, line, '^') orelse return null;
    // Verify everything before `^` is whitespace or `~` (pure caret line).
    for (line[0..caret]) |ch| {
        if (ch != ' ' and ch != '\t' and ch != '~') return null;
    }
    var span: u32 = 1;
    var j = caret + 1;
    while (j < line.len and line[j] == '~') : (j += 1) {
        span += 1;
    }
    // Check nothing non-whitespace follows.
    while (j < line.len) : (j += 1) {
        if (line[j] != ' ' and line[j] != '\t') return null;
    }
    return span;
}

fn parseLeadingUint(s: []const u8) ?u32 {
    var end: usize = 0;
    while (end < s.len and s[end] >= '0' and s[end] <= '9') : (end += 1) {}
    if (end == 0) return null;
    return std.fmt.parseInt(u32, s[0..end], 10) catch null;
}

fn isIgnoredPath(path: []const u8) bool {
    return std.mem.indexOf(u8, path, "/lib/std/") != null or
        std.mem.indexOf(u8, path, "zig-pkg/") != null or
        std.mem.indexOf(u8, path, ".zig-cache/") != null;
}

fn extractFallbackMessage(clean: []const u8) []const u8 {
    var it = std.mem.splitScalar(u8, clean, '\n');
    while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t\r");
        if (l.len == 0) continue;
        if (std.mem.startsWith(u8, l, "+-") or std.mem.startsWith(u8, l, "Build Summary")) continue;
        return l;
    }
    return "Compilation or reload failed";
}

fn stripAnsi(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, raw.len);
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (raw[i] == 0x1b and i + 1 < raw.len and raw[i + 1] == '[') {
            i += 2;
            while (i < raw.len and raw[i] != 'm') : (i += 1) {}
            continue;
        }
        try out.append(allocator, raw[i]);
    }
    return out.toOwnedSlice(allocator);
}

/// Read real source lines around `diag.line` (`line-2 .. line+3`) from disk
/// and infer the enclosing Zig function name (`fn foo(...)`) for the Next.js-style
/// `file.zig (line:col) @ fnName` code-frame header.
fn populateCodeFrame(
    allocator: std.mem.Allocator,
    diag: *HmrDiagnostic,
    fallback_line: ?[]const u8,
) !void {
    if (diag.file.len == 0 or diag.line == 0) return;

    if (readFileSmall(allocator, diag.file, 2 * 1024 * 1024)) |src_bytes| {
        defer allocator.free(src_bytes);

        var lines: std.ArrayList([]const u8) = .empty;
        defer lines.deinit(allocator);
        var it = std.mem.splitScalar(u8, src_bytes, '\n');
        while (it.next()) |raw_l| {
            try lines.append(allocator, std.mem.trimEnd(u8, raw_l, "\r"));
        }

        if (diag.line <= lines.items.len) {
            const start_line: u32 = if (diag.line > 2) diag.line - 2 else 1;
            const end_line: u32 = @min(@as(u32, @intCast(lines.items.len)), diag.line + 3);
            var ln = start_line;
            while (ln <= end_line) : (ln += 1) {
                const raw_text = lines.items[ln - 1];
                const expanded = try expandTabs(allocator, raw_text);
                try diag.code_lines.append(allocator, .{
                    .line_number = ln,
                    .text = expanded,
                    .is_errored = (ln == diag.line),
                });
            }
            // Dedent common leading spaces across displayed context lines (like Next.js codeframe)
            // and adjust `diag.col` by the exact stripped count so `^~~~~` stays column-exact!
            var min_indent: usize = std.math.maxInt(usize);
            for (diag.code_lines.items) |cl| {
                if (std.mem.trim(u8, cl.text, " ").len == 0) continue;
                var sp: usize = 0;
                while (sp < cl.text.len and cl.text[sp] == ' ') : (sp += 1) {}
                if (sp < min_indent) min_indent = sp;
            }
            if (min_indent > 0 and min_indent != std.math.maxInt(usize)) {
                for (diag.code_lines.items) |*cl| {
                    if (cl.text.len >= min_indent) {
                        const trimmed_dup = try allocator.dupe(u8, cl.text[min_indent..]);
                        allocator.free(cl.text);
                        cl.text = trimmed_dup;
                    }
                }
                diag.code_dedent = @intCast(min_indent);
            }
            // Scan upward from `diag.line` to find enclosing `fn <name>(` or `const <Name> = struct/union/enum`.
            if (diag.symbol.len == 0) {
                var scan: usize = diag.line;
                while (scan > 0) {
                    scan -= 1;
                    if (extractZigFnName(lines.items[scan])) |fn_name| {
                        allocator.free(diag.symbol);
                        diag.symbol = try allocator.dupe(u8, fn_name);
                        break;
                    }
                    if (extractZigTypeDecl(lines.items[scan])) |ty_name| {
                        allocator.free(diag.symbol);
                        diag.symbol = try allocator.dupe(u8, ty_name);
                        break;
                    }
                }
            }
            if (diag.symbol.len == 0) {
                allocator.free(diag.symbol);
                diag.symbol = try allocator.dupe(u8, "<module root>");
            }
            return;
        }
    } else |_| {}

    if (fallback_line) |fb| {
        try diag.code_lines.append(allocator, .{
            .line_number = diag.line,
            .text = try expandTabs(allocator, fb),
            .is_errored = true,
        });
    }
}

fn extractZigTypeDecl(line: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimStart(u8, line, " \t");
    if (std.mem.indexOf(u8, trimmed, "= struct") == null and
        std.mem.indexOf(u8, trimmed, "= union") == null and
        std.mem.indexOf(u8, trimmed, "= enum") == null) return null;
    const kw = "const ";
    const pos = std.mem.indexOf(u8, trimmed, kw) orelse return null;
    const after = trimmed[pos + kw.len ..];
    const eq = std.mem.indexOfScalar(u8, after, '=') orelse return null;
    const name = std.mem.trim(u8, after[0..eq], " \t");
    if (name.len == 0) return null;
    return name;
}

fn extractZigFnName(line: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimStart(u8, line, " \t");
    const fn_kw = "fn ";
    const pos = std.mem.indexOf(u8, trimmed, fn_kw) orelse return null;
    if (pos > 0 and trimmed[pos - 1] != ' ') return null;
    const after = trimmed[pos + fn_kw.len ..];
    const lparen = std.mem.indexOfScalar(u8, after, '(') orelse return null;
    const name = std.mem.trim(u8, after[0..lparen], " \t");
    if (name.len == 0) return null;
    return name;
}

fn expandTabs(allocator: std.mem.Allocator, line: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (line) |ch| {
        if (ch == '\t') {
            try out.appendSlice(allocator, "    ");
        } else {
            try out.append(allocator, ch);
        }
    }
    return out.toOwnedSlice(allocator);
}

fn readFileSmall(allocator: std.mem.Allocator, path: []const u8, max_bytes: usize) ![]u8 {
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);
    const fd = std.c.open(path_z.ptr, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
    if (fd < 0) return error.FileNotFound;
    defer _ = std.c.close(fd);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var buf: [16384]u8 = undefined;
    while (out.items.len < max_bytes) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n < 0) return error.ReadFailed;
        if (n == 0) break;
        const take: usize = @min(@as(usize, @intCast(n)), max_bytes - out.items.len);
        try out.appendSlice(allocator, buf[0..take]);
    }
    return out.toOwnedSlice(allocator);
}
