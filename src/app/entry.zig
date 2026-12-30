//! `zer0.entry`: one `main` that is a normal executable or, built as a shared
//! library, a hot-reloadable guest.
const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform.zig");
const guest = @import("../hmr/guest.zig");
const WindowOptions = @import("types.zig").WindowOptions;

/// ```zig
/// pub const main = zer0.entry(MyApp, .{ .title = "My App", .width = 800, .height = 600 });
/// ```
/// `--smoke` presents three frames and exits; `--trace` prints runtime stats;
/// `--profile` prints where each frame's time goes.
/// Other arguments are left alone. To act on your own flags, write `main`
/// yourself and call `zer0.runWith`.
pub fn entry(comptime App: type, comptime options: WindowOptions) fn (std.process.Init) anyerror!void {
    const Holder = struct {
        comptime {
            if (builtin.output_mode == .Lib) guest.exportApp(App, options);
        }
        fn main(init: std.process.Init) anyerror!void {
            if (builtin.output_mode != .Exe) return;
            var args = init.minimal.args.iterate();
            _ = args.next();
            var window = options;
            while (args.next()) |arg| {
                if (std.mem.eql(u8, arg, "--smoke")) window.frame_limit = 3;
                if (std.mem.eql(u8, arg, "--trace")) window.trace = true;
                if (std.mem.eql(u8, arg, "--profile")) window.profile = true;
            }
            try platform.runWindow(App, init.gpa, init.io, window);
        }
    };
    return Holder.main;
}
