//! Small things: a spinner, keys, icon buttons, and what tells people things.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

pub const Pieces = struct {
    const UI = z.UI(Pieces);

    window: ?*z.Window = null,
    asking: bool = false,
    deleted: u32 = 0,

    pub fn view(self: *const Pieces, ui: *UI) UI.Node {
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "Small pieces"),
            ui.row(.{ .style = s.gap(2.5).items(.center), .children = &.{
                ui.spinner(.{}),
                ui.text(.{ .value = "Loading", .style = s.fg(.muted) }),
            } }),
            ui.link(.{ .label = "Read the guide", .url = "https://zer0-ui.vercel.app" }),
            keys(ui),
            parts.caption(ui, "Icon buttons with tooltips"),
            icons(ui),
            parts.caption(ui, "Toasts"),
            toasts(ui),
            parts.caption(ui, "A question"),
            ui.button(.{
                .label = "Delete notes.txt",
                .variant = .destructive,
                .onClick = ask,
            }),
            if (self.deleted == 0) .empty else ui.text(.{
                .value = ui.fmt("Deleted {d} times", .{self.deleted}),
                .style = s.text(.sm).fg(.muted),
            }),
            if (!self.asking) .empty else ui.confirm(.{
                .title = "Delete notes.txt?",
                .text = "The file goes to the bin. You can bring it back from there.",
                .action = "Delete",
                .danger = true,
                .onConfirm = delete,
                .onCancel = keep,
            }),
        } });
    }

    fn keys(ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(1).items(.center).fg(.muted), .children = &.{
            ui.keyHint("Ctrl"),
            ui.keyHint("K"),
            ui.text(.{ .value = "opens the command palette" }),
        } });
    }

    fn icons(ui: *UI) UI.Node {
        const names = [_][]const u8{
            "Add", "Remove", "Search", "Pick a date", "Warnings", "Close",
        };
        const marks = [_]z.Icon{
            .plus, .minus, .search, .calendar, .warning, .close,
        };
        var row = ui.beginRow(.{ .style = s.gap(1) });
        for (names, marks) |name, mark| {
            row.append(ui.iconButton(.{ .icon = mark, .label = name }));
        }
        return row.end();
    }

    fn toasts(ui: *UI) UI.Node {
        const tones = [_]z.Tone{ .info, .success, .warning, .danger };
        var row = ui.beginRow(.{ .style = s.gap(1.5).wrap() });
        for (tones) |tone| row.append(ui.button(.{
            .label = @tagName(tone),
            .variant = .secondary,
            .onClick = ui.bind(tell, tone),
        }));
        return row.end();
    }

    fn tell(self: *Pieces, tone: z.Tone) void {
        self.window.?.toastWith(self, switch (tone) {
            .success => .{ .title = "Upload finished", .tone = tone },
            .warning => .{
                .title = "Low disk space",
                .text = "Less than 1 GB is left.",
                .tone = tone,
                .duration_ms = 0,
            },
            .danger => .{
                .title = "File deleted",
                .tone = tone,
                .action = "Undo",
                .onAction = undo,
            },
            else => .{
                .title = "Saved to drafts",
                .text = "Your changes are kept on this computer.",
                .tone = tone,
            },
        });
    }

    fn undo(self: *Pieces) void {
        self.deleted -|= 1;
    }

    fn ask(self: *Pieces) void {
        self.asking = true;
    }

    fn keep(self: *Pieces) void {
        self.asking = false;
    }

    fn delete(self: *Pieces) void {
        self.asking = false;
        self.deleted += 1;
    }
};
