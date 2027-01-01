//! Hot reload fixture: a `main` that fails, after which the app before it goes on.
const std = @import("std");
const z = @import("zer0");

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();
    return error.DeliberateFailure;
}
