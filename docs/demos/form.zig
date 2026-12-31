//! A form with a rule for each field. Problems show once a field was touched
//! or the form was sent.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { name: []const u8, email: []const u8, send };
    const Values = struct { name: []const u8, email: []const u8 };
    const Field = zer0.ui.widgets.FormFieldOptions;
    const Result = zer0.reactive.form.ValidationResult;

    form: zer0.Form(Values),
    sent: zer0.Cell(bool),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
        var form = try zer0.Form(Values).init(allocator, graph, .{ .name = "", .email = "" });
        errdefer form.deinit();
        try form.rule(.name, required);
        try form.rule(.email, address);
        return .{ .form = form, .sent = try .create(graph, false) };
    }

    pub fn deinit(self: *App) void {
        self.form.deinit();
    }

    fn required(text: []const u8) Result {
        return if (text.len == 0) .{ .invalid = "A name is needed." } else .valid;
    }

    fn address(text: []const u8) Result {
        return if (std.mem.findScalar(u8, text, '@') == null) .{ .invalid = "An address has an @." } else .valid;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var box = try page.column(.box, .{ .gap = 14, .width = .{ .px = 300 } });
        var name = try self.form.formField(&box, .name_field, .name, Field{ .label = "Name", .required = true });
        try name.textField(.input, .{ .change = .to(.name), .width = .fill });
        var email = try self.form.formField(&box, .email_field, .email, Field{ .label = "Email", .help = "Only for the receipt.", .required = true });
        try email.textField(.input, .{ .change = .to(.email), .width = .fill });
        try box.button(.send, .{ .label = if (try v.read(self.sent)) "Sent" else "Send", .activate = .send });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .name => |text| try self.form.set(.name, text),
            .email => |text| try self.form.set(.email, text),
            .send => if (try self.form.submit()) {
                try self.form.finishSubmit(null);
                try self.sent.set(true);
            },
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Form", .width = 480, .height = 320 });
