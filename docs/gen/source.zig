//! Reads zer0's source with the compiler's own parser: the options, methods and
//! comments the site shows are the ones in the code.
const std = @import("std");
const Ast = std.zig.Ast;

pub const Field = struct { name: []const u8, type: []const u8, default: ?[]const u8, doc: []const u8 };
pub const Method = struct { name: []const u8, signature: []const u8, doc: []const u8 };
pub const Type = struct { doc: []const u8, file: []const u8, fields: []const Field, methods: []const Method };

const File = struct { path: []const u8, ast: Ast };

pub const Source = struct {
    arena: std.mem.Allocator,
    files: []const File,

    /// Parses every file of `paths`, relative to `dir`.
    pub fn load(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, paths: []const []const u8) !Source {
        const files = try arena.alloc(File, paths.len);
        for (paths, files) |path, *file| {
            const text = try dir.readFileAlloc(io, path, arena, .limited(8 << 20));
            file.* = .{ .path = path, .ast = try .parse(arena, try arena.dupeSentinel(u8, text, 0), .{ .mode = .zig }) };
        }
        return .{ .arena = arena, .files = files };
    }

    /// The struct called `name`: `const name = struct {…}`, or what
    /// `fn name(…) type` returns. `path/file.zig:name` looks in one file only.
    pub fn find(self: Source, name: []const u8) !?Type {
        const colon = std.mem.findScalar(u8, name, ':');
        const wanted = if (colon) |c| name[c + 1 ..] else name;
        for (self.files) |file| {
            if (colon) |c| if (!std.mem.endsWith(u8, file.path, name[0..c])) continue;
            const ast = file.ast;
            for (0..ast.nodes.len) |i| {
                const node: Ast.Node.Index = @fromBackingInt(@as(u32, @intCast(i)));
                var buffer: [1]Ast.Node.Index = undefined;
                if (ast.fullVarDecl(node)) |decl| {
                    if (!std.mem.eql(u8, ast.tokenSlice(decl.ast.mut_token + 1), wanted)) continue;
                    const value = decl.ast.init_node.unwrap() orelse continue;
                    return try self.typeAt(file, value, try self.docBefore(ast, decl.firstToken())) orelse continue;
                }
                if (ast.nodeTag(node) != .fn_decl) continue;
                const proto = ast.fullFnProto(&buffer, node).?;
                if (!std.mem.eql(u8, ast.tokenSlice(proto.name_token orelse continue), wanted)) continue;
                const body = ast.nodeData(node).node_and_node[1];
                const container = firstContainer(ast, ast.firstToken(body), ast.lastToken(body)) orelse continue;
                return try self.typeAt(file, container, try self.docBefore(ast, proto.firstToken()));
            }
        }
        return null;
    }

    /// The method `name` of any struct, for its comment and signature.
    pub fn method(self: Source, name: []const u8) !?Method {
        for (self.files) |file| {
            const ast = file.ast;
            for (0..ast.nodes.len) |i| {
                const node: Ast.Node.Index = @fromBackingInt(@as(u32, @intCast(i)));
                if (ast.nodeTag(node) != .fn_decl) continue;
                const m = try self.methodAt(ast, node) orelse continue;
                if (std.mem.eql(u8, m.name, name)) return m;
            }
        }
        return null;
    }

    /// The outermost struct or union between two tokens.
    fn firstContainer(ast: Ast, from: Ast.TokenIndex, to: Ast.TokenIndex) ?Ast.Node.Index {
        var best: ?Ast.Node.Index = null;
        for (0..ast.nodes.len) |i| {
            const node: Ast.Node.Index = @fromBackingInt(@as(u32, @intCast(i)));
            var buffer: [2]Ast.Node.Index = undefined;
            if (ast.nodeTag(node) == .root or ast.fullContainerDecl(&buffer, node) == null) continue;
            const first = ast.firstToken(node);
            if (first < from or first > to) continue;
            if (best == null or first < ast.firstToken(best.?)) best = node;
        }
        return best;
    }

    fn typeAt(self: Source, file: File, node: Ast.Node.Index, doc: []const u8) !?Type {
        const ast = file.ast;
        var buffer: [2]Ast.Node.Index = undefined;
        const container = ast.fullContainerDecl(&buffer, node) orelse return null;
        var fields: std.ArrayList(Field) = .empty;
        var methods: std.ArrayList(Method) = .empty;
        for (container.ast.members) |member| {
            if (ast.fullContainerField(member)) |field| {
                try fields.append(self.arena, .{
                    .name = ast.tokenSlice(field.ast.main_token),
                    .type = if (field.ast.type_expr.unwrap()) |t| try self.oneLine(ast.getNodeSource(t)) else "",
                    .default = if (field.ast.value_expr.unwrap()) |v| try self.oneLine(ast.getNodeSource(v)) else null,
                    .doc = try self.docBefore(ast, field.firstToken()),
                });
            } else if (ast.nodeTag(member) == .fn_decl) {
                if (try self.methodAt(ast, member)) |m| try methods.append(self.arena, m);
            }
        }
        return .{ .doc = doc, .file = file.path, .fields = fields.items, .methods = methods.items };
    }

    fn methodAt(self: Source, ast: Ast, node: Ast.Node.Index) !?Method {
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = ast.fullFnProto(&buffer, node).?;
        if (proto.visib_token == null) return null;
        const body = ast.nodeData(node).node_and_node[1];
        const start = ast.tokenStart(proto.ast.fn_token);
        const end = ast.tokenStart(ast.firstToken(body));
        return .{
            .name = ast.tokenSlice(proto.name_token orelse return null),
            .signature = try self.oneLine(ast.source[start..end]),
            .doc = try self.docBefore(ast, proto.firstToken()),
        };
    }

    /// The `///` lines above a token, without the slashes.
    fn docBefore(self: Source, ast: Ast, token: Ast.TokenIndex) ![]const u8 {
        var first = token;
        while (first > 0 and ast.tokenTag(first - 1) == .doc_comment) first -= 1;
        var out: std.ArrayList(u8) = .empty;
        for (first..token) |t| {
            const line = ast.tokenSlice(@intCast(t))[3..];
            if (out.items.len > 0) try out.append(self.arena, '\n');
            try out.appendSlice(self.arena, if (std.mem.startsWith(u8, line, " ")) line[1..] else line);
        }
        return std.mem.trim(u8, out.items, " \n");
    }

    fn oneLine(self: Source, text: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |line| {
            // Comments inside an `enum { … }` would run into the names.
            if (std.mem.startsWith(u8, std.mem.trim(u8, line, " "), "//")) continue;
            var words = std.mem.tokenizeAny(u8, line, " \t");
            while (words.next()) |word| {
                if (out.items.len > 0) try out.append(self.arena, ' ');
                try out.appendSlice(self.arena, word);
            }
        }
        // A list that was split over lines ends in a comma.
        const joined = try std.mem.replaceOwned(u8, self.arena, out.items, "( ", "(");
        const closed = try std.mem.replaceOwned(u8, self.arena, joined, ", )", ")");
        return std.mem.replaceOwned(u8, self.arena, closed, ", }", " }");
    }
};
