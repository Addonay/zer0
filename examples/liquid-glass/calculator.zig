//! An amount to send, from a keypad.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");
const confirm = @import("confirm.zig");
const Showcase = @import("../liquid-glass.zig").Showcase;
const UI = Showcase.UI;

pub const State = struct {
    amount: u64 = 56_000,
    currency: usize = 0,
    preset: usize = 2,

    pub fn symbol(self: *const State) []const u8 {
        return currencies[self.currency].symbol;
    }
};

const currencies = [_]struct { name: []const u8, symbol: []const u8 }{
    .{ .name = "USD", .symbol = "$" },
    .{ .name = "EUR", .symbol = "€" },
    .{ .name = "GBP", .symbol = "£" },
};

const presets = [_]struct { label: []const u8, amount: u64 }{
    .{ .label = "$10", .amount = 10_000 },
    .{ .label = "$50", .amount = 50_000 },
    .{ .label = "$100", .amount = 56_000 },
    .{ .label = "$500", .amount = 120_000 },
    .{ .label = "$1000", .amount = 250_000 },
};

pub fn view(ui: *UI, state: *const State) UI.Node {
    return ui.col(.{ .style = s.fill().p(4), .children = &.{
        ui.row(.{ .style = s.hPx(46).items(.center), .children = &.{
            ui.text(.{
                .value = amountOf(ui, state),
                .style = s.grow().textPx(30).font(.semibold),
            }),
            ui.button(.{
                .label = "Next currency",
                .onClick = nextCurrency,
                .style = s.px(2.5).py(0).hPx(24).rounded(.full).center(),
                .content = parts.withChevron(ui, currencies[state.currency].name),
            }),
        } }),
        ui.divider(.horizontal),
        presetRow(ui, state),
        keypad(ui, state),
    } });
}

/// With a dot between thousands: `$56.000`.
fn amountOf(ui: *UI, state: *const State) []const u8 {
    const symbol = state.symbol();
    const n = state.amount;
    if (n < 1000) return ui.fmt("{s}{d}", .{ symbol, n });
    if (n < 1_000_000) return ui.fmt("{s}{d}.{d:0>3}", .{ symbol, n / 1000, n % 1000 });
    const thousands = n / 1000 % 1000;
    return ui.fmt("{s}{d}.{d:0>3}.{d:0>3}", .{ symbol, n / 1_000_000, thousands, n % 1000 });
}

fn presetRow(ui: *UI, state: *const State) UI.Node {
    var row = ui.beginRow(.{ .style = s.hPx(50).items(.center).justify(.between) });
    for (presets, 0..) |preset, i| row.append(parts.choice(ui, .{
        .label = preset.label,
        .selected = i == state.preset,
        .onClick = ui.bind(pickPreset, i),
        .style = s.wPx(44).fg(.muted).hover(s.fg(.text)),
        .chosen = s.bg(.primary).fg(parts.ink),
    }));
    return row.end();
}

fn keypad(ui: *UI, state: *const State) UI.Node {
    const cream = s.bg(.secondary).fg(parts.ink);
    return ui.row(.{ .style = s.gap(2), .children = &.{
        column(ui, &.{
            digit(ui, 1), digit(ui, 4), digit(ui, 7),
            key(ui, .{
                .label = "Next currency",
                .face = ui.text(.{ .value = state.symbol() }),
                .style = cream,
                .onClick = nextCurrency,
            }),
        }),
        column(ui, &.{ digit(ui, 2), digit(ui, 5), digit(ui, 8), digit(ui, 0) }),
        column(ui, &.{
            digit(ui, 3), digit(ui, 6), digit(ui, 9),
            key(ui, .{
                .label = "Three zeros",
                .face = ui.text(.{ .value = "." }),
                .style = parts.well,
                .onClick = thousand,
            }),
        }),
        column(ui, &.{
            key(ui, .{
                .label = "Delete",
                .face = ui.icon(.arrow_left),
                .style = cream,
                .onClick = delete,
            }),
            key(ui, .{
                .label = "Clear",
                .face = ui.text(.{ .value = "C" }),
                .style = cream,
                .onClick = clear,
            }),
            key(ui, .{
                .label = "Confirm",
                .face = ui.icon(.check),
                .style = s.hPx(116).bg(.primary).fg(parts.ink),
                .onClick = send,
            }),
        }),
    } });
}

fn column(ui: *UI, keys: []const UI.Node) UI.Node {
    return ui.col(.{ .style = s.gap(2), .children = keys });
}

fn digit(ui: *UI, which: u8) UI.Node {
    const name = ui.fmt("{d}", .{which});
    return key(ui, .{
        .label = name,
        .face = ui.text(.{ .value = name }),
        .style = parts.well,
        .onClick = ui.bind(typeDigit, which),
    });
}

const Key = struct {
    label: []const u8,
    face: UI.Node,
    style: z.Style,
    onClick: UI.Click,
};

fn key(ui: *UI, options: Key) UI.Node {
    return ui.button(.{
        .label = options.label,
        .variant = .bare,
        .onClick = options.onClick,
        .content = options.face,
        .style = s.sizePx(54).roundedPx(27).textPx(18).font(.medium).center()
            .active(s.scale(0.94)).with(options.style),
    });
}

// ---- what can happen ----

fn nextCurrency(self: *Showcase) void {
    self.calculator.currency = (self.calculator.currency + 1) % currencies.len;
    self.stir();
}

fn pickPreset(self: *Showcase, which: usize) void {
    self.calculator.preset = which;
    self.calculator.amount = presets[which].amount;
    self.stir();
}

fn typeDigit(self: *Showcase, which: u8) void {
    const amount = &self.calculator.amount;
    if (amount.* < 100_000_000) amount.* = amount.* * 10 + which;
    self.stir();
}

fn thousand(self: *Showcase) void {
    if (self.calculator.amount < 1_000_000) self.calculator.amount *= 1000;
    self.stir();
}

fn delete(self: *Showcase) void {
    self.calculator.amount /= 10;
    self.stir();
}

fn clear(self: *Showcase) void {
    self.calculator.amount = 0;
    self.stir();
}

fn send(self: *Showcase) void {
    if (self.calculator.amount > 0) confirm.toggle(self);
}
