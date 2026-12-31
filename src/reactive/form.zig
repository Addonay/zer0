//! Forms (PLAN D.5): values, touched and dirty flags, validation rules and
//! submitting only when every field is valid, all in reactive cells so the
//! view shows each problem as it appears.
//!
//! `Form(Values)` is the one apps use: one field per field of `Values`.
//!
//! ```zig
//! const Signup = struct { name: []const u8, email: []const u8 };
//! form: zer0.Form(Signup),
//! // init:   self.form = try .init(allocator, graph, .{ .name = "", .email = "" });
//! //         try self.form.rule(.email, needsAt);
//! // view:   var f = try self.form.formField(v, .email_field, .email, .{ .label = "Email" });
//! //         try f.textField(.input, .{ .change = .to(.email_typed) });
//! // action: .email_typed => |t| try self.form.set(.email, t),
//! //         .submit => if (try self.form.submit()) { ... send, then self.form.finishSubmit(null) },
//! ```
//!
//! `FieldState(T)` and `FormController` are the parts it is made of, for
//! forms whose fields live elsewhere.
const std = @import("std");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const cell_mod = @import("cell.zig");
const tx_mod = @import("tx.zig");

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
            try tx.apply();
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
            try tx.apply();
        }

        pub fn setValidating(self: *Self, active: bool) !void {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.validating_cell, active);
            try tx.apply();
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
            try tx.apply();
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
            try tx.apply();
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
            try tx.apply();
        }

        pub fn evaluateSync(self: *const Self, val: T) ?[]const u8 {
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
        try tx.apply();
        return true;
    }

    pub fn finishSubmit(self: *FormController, err_msg: ?[]const u8) !void {
        var tx = try tx_mod.Tx.begin(self.graph);
        defer tx.deinit();
        try tx.set(self.submitting_cell, false);
        try tx.set(self.form_error_cell, err_msg);
        try tx.apply();
    }
};

/// A form with one field per field of `Values`. Text (`[]const u8`) values
/// are copied, so the borrowed text a field's `change` sends can be passed
/// straight to `set`.
pub fn Form(comptime Values: type) type {
    const info = @typeInfo(Values).@"struct";
    const names = info.field_names;
    const field_types = info.field_types;
    const States = blk: {
        var t: [names.len]type = undefined;
        for (field_types, 0..) |T, i| t[i] = FieldState(T);
        const fixed = t;
        break :blk @Tuple(&fixed);
    };
    return struct {
        const Self = @This();
        pub const Name = std.meta.FieldEnum(Values);

        allocator: std.mem.Allocator,
        graph: *graph_mod.Graph,
        fields: States,
        /// Copies of text values: the committed one and the newest stay.
        copies: [names.len]std.ArrayList([]u8),
        submitting: cell_mod.Cell(bool),
        submit_count: cell_mod.Cell(u64),
        form_error: cell_mod.Cell(?[]const u8),
        /// Set by a submit attempt: every problem shows from then on.
        attempted: cell_mod.Cell(bool),

        fn index(comptime name: Name) comptime_int {
            return @backingInt(name);
        }

        fn TypeOf(comptime name: Name) type {
            return field_types[index(name)];
        }

        /// A form holding `initial`. Text values are copied.
        pub fn init(allocator: std.mem.Allocator, graph: *graph_mod.Graph, initial: Values) !Self {
            var self: Self = .{
                .allocator = allocator,
                .graph = graph,
                .fields = undefined,
                .copies = @splat(.empty),
                .submitting = undefined,
                .submit_count = undefined,
                .form_error = undefined,
                .attempted = undefined,
            };
            var made: usize = 0;
            errdefer inline for (0..names.len) |i| {
                if (i < made) self.fields[i].deinit();
                self.freeCopies(i);
            };
            inline for (names, 0..) |n, i| {
                const v = @field(initial, n);
                const owned = if (field_types[i] == []const u8) try self.keep(i, v) else v;
                self.fields[i] = try FieldState(field_types[i]).init(graph, owned);
                made += 1;
            }
            self.submitting = try .create(graph, false);
            errdefer graph.disposeNode(self.submitting.nodeId());
            self.submit_count = try .create(graph, 0);
            errdefer graph.disposeNode(self.submit_count.nodeId());
            self.form_error = try .create(graph, null);
            errdefer graph.disposeNode(self.form_error.nodeId());
            self.attempted = try .create(graph, false);
            return self;
        }

        /// Frees the copies and the cells.
        pub fn deinit(self: *Self) void {
            inline for (0..names.len) |i| {
                self.fields[i].deinit();
                self.freeCopies(i);
            }
            self.graph.disposeNode(self.submitting.nodeId());
            self.graph.disposeNode(self.submit_count.nodeId());
            self.graph.disposeNode(self.form_error.nodeId());
            self.graph.disposeNode(self.attempted.nodeId());
            self.* = undefined;
        }

        fn freeCopies(self: *Self, i: usize) void {
            for (self.copies[i].items) |c| self.allocator.free(c);
            self.copies[i].deinit(self.allocator);
        }

        fn keep(self: *Self, i: usize, text: []const u8) ![]const u8 {
            try self.copies[i].ensureUnusedCapacity(self.allocator, 1);
            const c = try self.allocator.dupe(u8, text);
            self.copies[i].appendAssumeCapacity(c);
            return c;
        }

        /// Free the copies nothing can hold any more: all but the committed
        /// value (a failing action may still fall back to it), `newest` and
        /// the initial value (for `dirty` and `reset`).
        fn prune(self: *Self, i: usize, cell_node: anytype, newest: []const u8, initial: []const u8) void {
            const committed: ?[]const u8 = blk: {
                const rec = self.graph.resolveNodeConst(cell_node) orelse break :blk null;
                break :blk (rec.value.asConstPtr([]const u8) orelse break :blk null).*;
            };
            var k: usize = 0;
            while (k < self.copies[i].items.len) {
                const c = self.copies[i].items[k];
                const held = c.ptr == newest.ptr or c.ptr == initial.ptr or (if (committed) |cv| c.ptr == cv.ptr else false);
                if (held) {
                    k += 1;
                } else {
                    self.allocator.free(c);
                    _ = self.copies[i].swapRemove(k);
                }
            }
        }

        /// The state of one field, for reading its cells directly.
        pub fn field(self: *Self, comptime name: Name) *FieldState(TypeOf(name)) {
            return &self.fields[index(name)];
        }

        /// Add a rule; the first rule that fails gives the field's problem.
        pub fn rule(self: *Self, comptime name: Name, check: FieldState(TypeOf(name)).ValidatorFn) !void {
            try self.field(name).addValidator(check);
        }

        /// The user changed a field: it is touched and checked at once.
        pub fn set(self: *Self, comptime name: Name, value: TypeOf(name)) !void {
            const i = comptime index(name);
            const f = self.field(name);
            if (TypeOf(name) == []const u8) {
                const owned = try self.keep(i, value);
                errdefer {
                    self.allocator.free(@constCast(owned));
                    _ = self.copies[i].pop();
                }
                try f.setValue(owned, true);
                self.prune(i, f.value_cell.nodeId(), owned, f.initial);
            } else try f.setValue(value, true);
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(f.touched_cell, true);
            try tx.apply();
        }

        /// The value of a field now.
        pub fn get(self: *Self, comptime name: Name) !TypeOf(name) {
            return self.field(name).value();
        }

        /// All values at once. Text is borrowed until the field changes.
        pub fn values(self: *Self) !Values {
            var out: Values = undefined;
            inline for (names, 0..) |n, i| @field(out, n) = try self.fields[i].value();
            return out;
        }

        /// Whether any field differs from what it started with.
        pub fn isDirty(self: *Self) !bool {
            inline for (0..names.len) |i| if (try self.fields[i].isDirty()) return true;
            return false;
        }

        /// Every rule passes (checked now, whether touched or not).
        pub fn isValid(self: *Self) !bool {
            inline for (0..names.len) |i| {
                const v = try self.fields[i].value();
                if (self.fields[i].evaluateSync(v) != null) return false;
            }
            return true;
        }

        /// Try to submit: every field is checked and shows its problem.
        /// True only when all are valid and no submit is in progress; then
        /// `submitting` stays set until `finishSubmit`.
        pub fn submit(self: *Self) !bool {
            if (try self.submitting.get()) return false;
            var ok = true;
            inline for (0..names.len) |i| {
                if (!try self.fields[i].validate()) ok = false;
            }
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.attempted, true);
            if (ok) {
                try tx.set(self.submitting, true);
                try tx.set(self.submit_count, (try tx.get(self.submit_count)) + 1);
                try tx.set(self.form_error, null);
            }
            try tx.apply();
            return ok;
        }

        /// The submit ended; `err` is a problem with the form as a whole.
        pub fn finishSubmit(self: *Self, err: ?[]const u8) !void {
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.submitting, false);
            try tx.set(self.form_error, err);
            try tx.apply();
        }

        /// Back to `initial` (or the values it started with), untouched.
        pub fn reset(self: *Self, initial: ?Values) !void {
            inline for (names, 0..) |n, i| {
                const next: ?field_types[i] = if (initial) |iv| blk: {
                    const v = @field(iv, n);
                    break :blk if (field_types[i] == []const u8) try self.keep(i, v) else v;
                } else null;
                try self.fields[i].reset(next);
                if (field_types[i] == []const u8) {
                    self.prune(i, self.fields[i].value_cell.nodeId(), self.fields[i].initial, self.fields[i].initial);
                }
            }
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.attempted, false);
            try tx.set(self.form_error, null);
            try tx.apply();
        }

        /// The field's problem to show, read through `v` so the view
        /// rebuilds as it changes: empty until the field is touched or a
        /// submit was tried.
        pub fn problem(self: *Self, v: anytype, comptime name: Name) ![]const u8 {
            const f = self.field(name);
            const shown = (try v.read(f.touched_cell)) or (try v.read(self.attempted));
            const err = try v.read(f.error_cell);
            return if (shown) err orelse "" else "";
        }

        /// `v.formField` for one field, with its problem filled in.
        pub fn formField(self: *Self, v: anytype, key: anytype, comptime name: Name, opts: anytype) !@TypeOf(v.*) {
            var o = opts;
            o.problem = try self.problem(v, name);
            return v.formField(key, o);
        }
    };
}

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

test "Form copies text, marks touched fields, and submits only when valid" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    const Signup = struct { name: []const u8, age: u32 };
    var form = try Form(Signup).init(std.testing.allocator, &g, .{ .name = "", .age = 0 });
    defer form.deinit();
    try form.rule(.name, struct {
        fn check(v: []const u8) ValidationResult {
            return if (v.len == 0) .{ .invalid = "Enter a name" } else .valid;
        }
    }.check);
    try form.rule(.age, struct {
        fn check(v: u32) ValidationResult {
            return if (v < 18) .{ .invalid = "Too young" } else .valid;
        }
    }.check);

    try std.testing.expect(!try form.isValid());
    try std.testing.expect(!try form.submit());
    try std.testing.expect(try form.attempted.get());
    try std.testing.expectEqualStrings("Enter a name", (try form.field(.name).errorText()).?);

    var buf = "Ada".*;
    try form.set(.name, &buf);
    buf[0] = 'X';
    try std.testing.expectEqualStrings("Ada", try form.get(.name));
    try form.set(.name, "Ada L");
    try form.set(.name, "Ada Lovelace");
    // The newest copy and the initial one are left; the others were freed.
    try std.testing.expectEqual(@as(usize, 2), form.copies[0].items.len);
    try form.set(.age, 36);
    try std.testing.expect(try form.isDirty());
    try std.testing.expect(try form.submit());
    try std.testing.expect(!try form.submit());
    try form.finishSubmit(null);
    try std.testing.expectEqual(@as(u64, 1), try form.submit_count.get());
    try form.reset(null);
    try std.testing.expectEqualStrings("", try form.get(.name));
    try std.testing.expect(!try form.isDirty());
}
