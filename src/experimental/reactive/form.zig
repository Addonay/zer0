//! Reactive form and field validation engine (`FieldState(T)` and
//! `FormController`): tracks initial vs current values, `touched`, `dirty`,
//! `focused`, `validating`, sync & async error messages, cross-field validation,
//! reset, and submit gating driven by reactive cells.
const std = @import("std");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub const ValidationResult = union(enum) {
    valid,
    invalid: []const u8,

    pub fn isValid(self: ValidationResult) bool {
        return self == .valid;
    }
};

/// Complete reactive state for one form input field.
pub fn FieldState(comptime T: type) type {
    return struct {
        graph: *graph_mod.Graph,
        initial: T,
        value_cell: cell_mod.Cell(T),
        touched_cell: cell_mod.Cell(bool),
        dirty_cell: cell_mod.Cell(bool),
        focused_cell: cell_mod.Cell(bool),
        validating_cell: cell_mod.Cell(bool),
        error_cell: cell_mod.Cell(?[]const u8),
        sync_error: ?[]const u8 = null,
        async_error: ?[]const u8 = null,
        validators: std.ArrayList(ValidatorFn) = .empty,

        pub const ValidatorFn = *const fn (T) ValidationResult;
        const Self = @This();

        pub fn init(graph: *graph_mod.Graph, initial: T) !Self {
            const value_cell = try cell_mod.Cell(T).create(graph, initial);
            errdefer graph.disposeNode(value_cell.nodeId());
            const touched_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(touched_cell.nodeId());
            const dirty_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(dirty_cell.nodeId());
            const focused_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(focused_cell.nodeId());
            const validating_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(validating_cell.nodeId());
            const error_cell = try cell_mod.Cell(?[]const u8).create(graph, null);

            return .{
                .graph = graph,
                .initial = initial,
                .value_cell = value_cell,
                .touched_cell = touched_cell,
                .dirty_cell = dirty_cell,
                .focused_cell = focused_cell,
                .validating_cell = validating_cell,
                .error_cell = error_cell,
            };
        }

        pub fn deinit(self: *Self) void {
            self.validators.deinit(self.graph.allocator);
            self.graph.disposeNode(self.value_cell.nodeId());
            self.graph.disposeNode(self.touched_cell.nodeId());
            self.graph.disposeNode(self.dirty_cell.nodeId());
            self.graph.disposeNode(self.focused_cell.nodeId());
            self.graph.disposeNode(self.validating_cell.nodeId());
            self.graph.disposeNode(self.error_cell.nodeId());
            self.* = undefined;
        }

        pub fn addValidator(self: *Self, validator: ValidatorFn) !void {
            try self.validators.append(self.graph.allocator, validator);
        }

        pub fn value(self: *const Self) !T {
            return self.value_cell.peek(self.graph);
        }

        pub fn isDirty(self: *const Self) !bool {
            return self.dirty_cell.peek(self.graph);
        }

        pub fn isTouched(self: *const Self) !bool {
            return self.touched_cell.peek(self.graph);
        }

        pub fn isValid(self: *const Self) !bool {
            return (try self.error_cell.peek(self.graph)) == null and
                !(try self.validating_cell.peek(self.graph));
        }

        pub fn errorText(self: *const Self) !?[]const u8 {
            return self.error_cell.peek(self.graph);
        }

        pub fn setValue(self: *Self, next: T, validate_now: bool) !void {
            const dirty = !equality.valueEql(T, self.initial, next);
            // Any value change clears an obsolete async error from the previous input.
            self.async_error = null;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.value_cell, next);
            try tx.set(self.dirty_cell, dirty);
            if (validate_now) {
                self.sync_error = self.evaluateSync(next);
                try tx.set(self.error_cell, self.sync_error);
            }
            _ = try tx.commit();
        }

        pub fn setFocused(self: *Self, focused: bool) !void {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.focused_cell, focused);
            if (!focused) {
                try tx.set(self.touched_cell, true);
                const cur = try tx.get(self.value_cell);
                self.sync_error = self.evaluateSync(cur);
                try tx.set(self.error_cell, self.sync_error orelse self.async_error);
            }
            _ = try tx.commit();
        }

        pub fn setValidating(self: *Self, active: bool) !void {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.validating_cell, active);
            _ = try tx.commit();
        }

        pub fn setAsyncResult(self: *Self, result: ValidationResult) !void {
            self.async_error = switch (result) {
                .valid => null,
                .invalid => |msg| msg,
            };
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.validating_cell, false);
            try tx.set(self.error_cell, self.sync_error orelse self.async_error);
            _ = try tx.commit();
        }

        /// Force validation immediately and return whether the field is valid.
        pub fn validate(self: *Self) !bool {
            const cur = try self.value_cell.peek(self.graph);
            self.sync_error = self.evaluateSync(cur);
            const combined = self.sync_error orelse self.async_error;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.touched_cell, true);
            try tx.set(self.error_cell, combined);
            _ = try tx.commit();
            return combined == null and !(try self.validating_cell.peek(self.graph));
        }

        /// Reset value, errors, dirty, touched, and focus flags to initial state.
        pub fn reset(self: *Self, new_initial: ?T) !void {
            if (new_initial) |init_val| self.initial = init_val;
            self.sync_error = null;
            self.async_error = null;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.value_cell, self.initial);
            try tx.set(self.dirty_cell, false);
            try tx.set(self.touched_cell, false);
            try tx.set(self.focused_cell, false);
            try tx.set(self.validating_cell, false);
            try tx.set(self.error_cell, null);
            _ = try tx.commit();
        }

        fn evaluateSync(self: *const Self, val: T) ?[]const u8 {
            for (self.validators.items) |validator| {
                switch (validator(val)) {
                    .valid => {},
                    .invalid => |msg| return msg,
                }
            }
            return null;
        }
    };
}

/// Form-level coordinator aggregating multiple fields and submit state.
pub const FormController = struct {
    graph: *graph_mod.Graph,
    submitting_cell: cell_mod.Cell(bool),
    submit_count_cell: cell_mod.Cell(u64),
    form_error_cell: cell_mod.Cell(?[]const u8),
    entries: std.ArrayList(FieldEntry) = .empty,

    const FieldEntry = struct {
        ctx: *anyopaque,
        validate_fn: *const fn (*anyopaque) anyerror!bool,
        is_dirty_fn: *const fn (*const anyopaque) anyerror!bool,
        is_validating_fn: *const fn (*const anyopaque) anyerror!bool,
    };

    pub fn init(graph: *graph_mod.Graph) !FormController {
        const submitting_cell = try cell_mod.Cell(bool).create(graph, false);
        errdefer graph.disposeNode(submitting_cell.nodeId());
        const submit_count_cell = try cell_mod.Cell(u64).create(graph, 0);
        errdefer graph.disposeNode(submit_count_cell.nodeId());
        const form_error_cell = try cell_mod.Cell(?[]const u8).create(graph, null);
        return .{
            .graph = graph,
            .submitting_cell = submitting_cell,
            .submit_count_cell = submit_count_cell,
            .form_error_cell = form_error_cell,
        };
    }

    pub fn deinit(self: *FormController) void {
        self.entries.deinit(self.graph.allocator);
        self.graph.disposeNode(self.submitting_cell.nodeId());
        self.graph.disposeNode(self.submit_count_cell.nodeId());
        self.graph.disposeNode(self.form_error_cell.nodeId());
        self.* = undefined;
    }

    pub fn registerField(self: *FormController, comptime T: type, field: *FieldState(T)) !void {
        try self.entries.append(self.graph.allocator, .{
            .ctx = field,
            .validate_fn = struct {
                fn run(raw: *anyopaque) anyerror!bool {
                    const f: *FieldState(T) = @ptrCast(@alignCast(raw));
                    return f.validate();
                }
            }.run,
            .is_dirty_fn = struct {
                fn run(raw: *const anyopaque) anyerror!bool {
                    const f: *const FieldState(T) = @ptrCast(@alignCast(raw));
                    return f.isDirty();
                }
            }.run,
            .is_validating_fn = struct {
                fn run(raw: *const anyopaque) anyerror!bool {
                    const f: *const FieldState(T) = @ptrCast(@alignCast(raw));
                    return f.validating_cell.peek(f.graph);
                }
            }.run,
        });
    }

    pub fn isDirty(self: *const FormController) !bool {
        for (self.entries.items) |e| {
            if (try e.is_dirty_fn(e.ctx)) return true;
        }
        return false;
    }

    pub fn validateAll(self: *FormController) !bool {
        var all_ok = true;
        for (self.entries.items) |e| {
            if (!(try e.validate_fn(e.ctx))) all_ok = false;
        }
        return all_ok;
    }

    /// Gate submission: validates every field, blocks if busy/validating, and
    /// increments `submit_count_cell` only when submission is accepted.
    pub fn trySubmit(self: *FormController) !bool {
        if (try self.submitting_cell.peek(self.graph)) return false;
        for (self.entries.items) |e| {
            if (try e.is_validating_fn(e.ctx)) return false;
        }
        if (!(try self.validateAll())) return false;
        var tx = try tx_mod.Tx.begin(self.graph);
        defer tx.deinit();
        try tx.set(self.submitting_cell, true);
        try tx.set(self.submit_count_cell, (try tx.get(self.submit_count_cell)) + 1);
        try tx.set(self.form_error_cell, null);
        _ = try tx.commit();
        return true;
    }

    pub fn finishSubmit(self: *FormController, err_msg: ?[]const u8) !void {
        var tx = try tx_mod.Tx.begin(self.graph);
        defer tx.deinit();
        try tx.set(self.submitting_cell, false);
        try tx.set(self.form_error_cell, err_msg);
        _ = try tx.commit();
    }
};

test "form tracks dirty, touched, sync/async validation, reset, and submit gating" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var email = try FieldState([]const u8).init(&g, "");
    defer email.deinit();
    try email.addValidator(struct {
        fn check(val: []const u8) ValidationResult {
            if (val.len == 0) return .{ .invalid = "required" };
            if (std.mem.indexOfScalar(u8, val, '@') == null) return .{ .invalid = "missing @" };
            return .valid;
        }
    }.check);

    var form = try FormController.init(&g);
    defer form.deinit();
    try form.registerField([]const u8, &email);

    // Invalid empty submit blocked.
    try std.testing.expect(!(try form.trySubmit()));
    try std.testing.expectEqualStrings("required", (try email.errorText()).?);
    try std.testing.expect(try email.isTouched());

    // Enter valid email, async validation pending blocks submit.
    try email.setValue("ada@zer0.dev", true);
    try std.testing.expect(try email.isDirty());
    try std.testing.expect(try email.isValid());
    try email.setValidating(true);
    try std.testing.expect(!(try form.trySubmit()));

    // Async rejection blocks submit.
    try email.setAsyncResult(.{ .invalid = "already taken" });
    try std.testing.expect(!(try form.trySubmit()));
    try std.testing.expectEqualStrings("already taken", (try email.errorText()).?);

    // Changing input clears async error and allows submit.
    try email.setValue("grace@zer0.dev", true);
    try std.testing.expect(try form.trySubmit());
    try std.testing.expectEqual(@as(u64, 1), try form.submit_count_cell.peek(&g));
    try form.finishSubmit(null);

    try email.reset("grace@zer0.dev");
    try std.testing.expect(!(try email.isDirty()));
    try std.testing.expect(!(try email.isTouched()));
}
