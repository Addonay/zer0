//! A knob to slide across, or to press.
const z = @import("zer0");
const s = z.style;
const fx = @import("../shaders/effects.zig");
const parts = @import("parts.zig");
const Showcase = @import("../liquid-glass.zig").Showcase;
const UI = Showcase.UI;

pub const State = struct {
    /// From 0 at the left to 1 at the right.
    slide: fx.Spring = .{},
    /// Where the knob was when it was taken.
    taken: f32 = 0,
};

/// How far the knob goes, in pixels.
const travel = 210;

pub fn view(ui: *UI, state: *const State) UI.Node {
    const at = fx.clamp(state.slide.value, 0, 1);
    const middle = 1 - @min(1, 3 * @abs(at - 0.5));
    return ui.stack(.{ .style = s.fill(), .children = &.{
        ui.text(.{
            .value = if (at > 0.5) "Confirmed" else "Get Started",
            .style = s.absolute(.{ .left = 0, .right = 0, .top = 22 }).textCenter()
                .textPx(15).font(.medium).opacity(1 - 0.65 * middle),
        }),
        ui.row(.{
            .style = s.absolute(.{ .right = 14, .top = 24 }).opacity(@max(0, 1 - 1.8 * at)),
            .children = &.{ arrow(ui, 0.25), arrow(ui, 0.5), arrow(ui, 0.9) },
        }),
        ui.button(.{
            .label = if (at > 0.5) "Undo" else "Get started",
            .variant = .bare,
            .onClick = toggle,
            .onDrag = drag,
            .content = ui.icon(.check),
            .style = s.absolute(.{ .left = 8 + travel * at, .top = 8 }).sizePx(48)
                .roundedPx(24).center().bg(.text).fg(parts.ink)
                .hover(s.bg(.secondary)).transition(.fast),
        }),
    } });
}

fn arrow(ui: *UI, opacity: f32) UI.Node {
    return ui.iconWith(.{
        .icon = .chevron_right,
        .style = s.sizePx(16).mx(-0.75).opacity(opacity),
    });
}

pub fn toggle(self: *Showcase) void {
    const slide = &self.confirm.slide;
    slide.target = if (slide.target > 0.5) 0 else 1;
    self.stir();
}

fn drag(self: *Showcase, event: z.DragEvent) void {
    const state = &self.confirm;
    switch (event.phase) {
        .begin => state.taken = state.slide.value,
        .update => {
            const moved = event.total_dx / travel;
            state.slide = .at(fx.clamp(state.taken + moved, 0, 1));
        },
        .commit, .cancel => {
            state.slide.target = if (state.slide.value > 0.45) 1 else 0;
            self.start();
        },
    }
}
