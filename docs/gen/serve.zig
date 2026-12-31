//! Shows a folder in the browser: a small web server for this computer only.
//!
//! Usage: serve <folder> [--port N]
const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    var dir = try Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);
    var port: u16 = 4173;
    var chosen = false;
    for (args[2..], 2..) |arg, i| if (std.mem.eql(u8, arg, "--port") and i + 1 < args.len) {
        port = try std.fmt.parseInt(u16, args[i + 1], 10);
        chosen = true;
    };

    var server = listen(io, port) catch |err| switch (err) {
        // Another one is running: take any free port, unless one was asked for.
        error.AddressInUse => if (chosen) return err else try listen(io, 0),
        else => return err,
    };
    var buffer: [64]u8 = undefined;
    try Io.File.stdout().writeStreamingAll(io, try std.fmt.bufPrint(&buffer, "\n  http://localhost:{d}\n\n", .{server.socket.address.getPort()}));

    var group: Io.Group = .init;
    defer group.cancel(io);
    while (true) group.async(io, serve, .{ io, dir, try server.accept(io) });
}

fn listen(io: Io, port: u16) !Io.net.Server {
    const address = Io.net.IpAddress.parse("127.0.0.1", port) catch unreachable;
    return address.listen(io, .{ .reuse_address = true });
}

fn serve(io: Io, dir: Io.Dir, stream: Io.net.Stream) void {
    defer stream.close(io);
    var in: [8192]u8 = undefined;
    var out: [8192]u8 = undefined;
    var reader = stream.reader(io, &in);
    var writer = stream.writer(io, &out);
    var http: std.http.Server = .init(&reader.interface, &writer.interface);
    while (http.reader.state == .ready) {
        var request = http.receiveHead() catch return;
        answer(io, dir, &request) catch return;
    }
}

fn answer(io: Io, dir: Io.Dir, request: *std.http.Server.Request) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const target = request.head.target;
    const path = std.mem.trimStart(u8, target[0 .. std.mem.findScalar(u8, target, '?') orelse target.len], "/");
    // Nothing outside the folder.
    if (std.mem.find(u8, path, "..") != null) return request.respond("Not found", .{ .status = .not_found });
    const file = if (path.len == 0 or path[path.len - 1] == '/') try std.mem.concat(arena, u8, &.{ path, "index.html" }) else path;
    const data = dir.readFileAlloc(io, file, arena, .limited(256 << 20)) catch |err| {
        // A folder without its slash: relative links need it.
        if (err == error.IsDir) return request.respond("", .{ .status = .moved_permanently, .extra_headers = &.{.{ .name = "location", .value = try std.fmt.allocPrint(arena, "/{s}/", .{path}) }} });
        return request.respond("Not found", .{ .status = .not_found });
    };
    try request.respond(data, .{ .extra_headers = &.{
        .{ .name = "content-type", .value = mime(file) },
        .{ .name = "cache-control", .value = "no-cache" },
    } });
}

fn mime(path: []const u8) []const u8 {
    const types = [_][2][]const u8{
        .{ ".html", "text/html; charset=utf-8" },
        .{ ".css", "text/css; charset=utf-8" },
        .{ ".js", "text/javascript; charset=utf-8" },
        .{ ".wasm", "application/wasm" },
        .{ ".json", "application/json" },
        .{ ".svg", "image/svg+xml" },
        .{ ".woff2", "font/woff2" },
        .{ ".png", "image/png" },
        .{ ".tar", "application/x-tar" },
    };
    for (types) |t| if (std.mem.endsWith(u8, path, t[0])) return t[1];
    return "text/plain; charset=utf-8";
}
