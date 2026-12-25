//! HMR test fixture v4: intentionally fails inside `view()` to verify
//! transactional rollback back to the previous live guest with full state intact.
const zer0 = @import("zer0");

const FailingGuestApp = struct {
    pub const Action = enum { noop };

    pub fn init(_: *zer0.reactive.Graph) !FailingGuestApp {
        return .{};
    }

    pub fn view(_: *FailingGuestApp, _: *zer0.ui.View(Action)) !void {
        return error.SimulatedGuestViewFailure;
    }

    pub fn onAction(_: *FailingGuestApp, _: Action) !void {}
};

comptime {
    zer0.hmr.exportApp(FailingGuestApp, .{
        .title = "Failing Guest",
        .width = 480,
        .height = 360,
    });
}
