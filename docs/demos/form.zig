//! A form with a rule for each field. Problems show once a field was touched
//! or the form was sent.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    form: z.Form(Order) = .{},
    done: bool = false,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.col(.{ .style = s.wPx(300).gap(3.5), .children = &.{
                ui.field(.{
                    .label = "Name",
                    .required = true,
                    .problem = self.form.problem(.name),
                    .control = ui.input(.{
                        .label = "Name",
                        .value = self.form.values.name.text(),
                        .onChange = setName,
                    }),
                }),
                ui.field(.{
                    .label = "Email",
                    .help = "Only for the receipt.",
                    .required = true,
                    .problem = self.form.problem(.email),
                    .control = ui.input(.{
                        .label = "Email",
                        .value = self.form.values.email.text(),
                        .onChange = setEmail,
                    }),
                }),
                ui.button(.{ .label = if (self.done) "Sent" else "Send", .onClick = send }),
            } }),
        } });
    }

    fn setName(self: *App, text: []const u8) void {
        self.form.set(.name, text);
    }

    fn setEmail(self: *App, text: []const u8) void {
        self.form.set(.email, text);
    }

    fn send(self: *App) void {
        if (self.form.submit()) self.done = true;
    }
};

const Order = struct {
    name: z.TextBuffer(60) = .{},
    email: z.TextBuffer(60) = .{},

    pub fn problem(self: *const Order, field: std.meta.FieldEnum(Order)) []const u8 {
        return switch (field) {
            .name => if (self.name.len == 0) "A name is needed." else "",
            .email => if (std.mem.findScalar(u8, self.email.text(), '@') == null)
                "An address has an @."
            else
                "",
        };
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Form", .width = 480, .height = 320 });
    try app.run();
}
