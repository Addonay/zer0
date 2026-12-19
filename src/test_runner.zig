//! Test runner that reports the suite as a tree grouped by source file.
//!
//! The stock runner prints one flat line per test, and `zig build` runs it in
//! server mode where only a pass/fail summary reaches the terminal. That makes
//! "what does this project actually test?" hard to answer without opening every
//! source file. This runner answers it: every test is grouped under the file it
//! lives in, and the finished tree is printed with per-file counts and timings.
//!
//! Two streams, because they answer different questions:
//!
//!   stderr - live progress, plus failure detail the moment it happens.
//!   stdout - the finished tree, so `2>/dev/null` leaves just the report.
//!
//! Zig fully qualifies every test name with the declaration path that contains
//! it (`core.version.test.pin is a full 40 character git commit`), and this
//! repository's layout mirrors that path segment for segment, so the
//! declaration path is enough to recover the file. `moduleToPath` documents
//! that reconstruction and its assumptions.
//!
//! build.zig selects it with `test_runner = .{ .mode = .simple, ... }`; the
//! `.simple` mode is what stops the build runner from switching us into the
//! server protocol, where our output would be swallowed.
//!
//! Updated for Zig 0.17. `std.testing.fuzz` now delegates to a `fuzz` function
//! in the root file (this file), so fuzz-test support is implemented below
//! alongside `log`. The runner also honours the arguments `zig test` passes
//! to a custom runner (`--seed=`, `--cache-dir=`) and the terminal detection
//! (`NO_COLOR` / `CLICOLOR_FORCE` / tty) that the stock runner applies.

const builtin = @import("builtin");
const std = @import("std");

const Io = std.Io;
const testing = std.testing;

pub const std_options: std.Options = .{
    .logFn = log,
};

/// All bookkeeping is carved out of this. Static memory keeps it out of any
/// allocator's leak report and means there is nothing to free on the way out.
/// Sized for a suite far larger than this project's.
const scratch_size = 4 * 1024 * 1024;
var scratch_buffer: [scratch_size]u8 = undefined;

/// Buffer for rendering one reconstructed path. Comfortably longer than any
/// path in a repository laid out like this one.
const path_buf_len = 256;

/// Longest leaf name printed before truncation, so one pathological test name
/// cannot wrap the tree and destroy the alignment below it.
const max_leaf_columns = 100;

/// Leaves slower than this get a duration. Below it the number is noise, and
/// this suite already runs to well over a hundred lines.
const show_duration_above_ns = std.time.ns_per_ms;

// --- state ------------------------------------------------------------------

/// Error-level logs seen by the current test. A test that passes while logging
/// is not clean, and reporting it as a plain pass would hide real output.
var log_err_count: usize = 0;

/// Tests that freed everything still get counted here when the allocator
/// reports a leak, so the failure survives into the exit code.
var leak_count: usize = 0;

/// Error-level logs across the whole run. `log_err_count` is per-test and reset
/// between tests, so it cannot answer "how much did this suite log?".
var total_log_count: usize = 0;

/// Whether the current test called `std.testing.fuzz`. Reset before each test
/// in `runAll`, set by `fuzz` below.
var is_fuzz_test: bool = false;

/// Colours for stderr failure detail. Empty strings unless stderr is a
/// colour-capable terminal; see `main`. Kept separate from the tree palette
/// because stdout and stderr are routinely redirected independently.
var err_palette: Palette = .{};

// --- types ------------------------------------------------------------------

const Status = enum {
    pass,
    skip,
    fail,

    fn glyph(s: Status) []const u8 {
        return switch (s) {
            .pass => "✔", // heavy check mark
            .skip => "○", // white circle
            .fail => "✘", // heavy ballot x
        };
    }
};

/// ANSI styling for one stream. Every field defaults to the empty string, so
/// a plain palette prints exactly the same text with no escapes at all.
const Palette = struct {
    reset: []const u8 = "",
    bold: []const u8 = "",
    dim: []const u8 = "",
    red: []const u8 = "",
    green: []const u8 = "",
    yellow: []const u8 = "",
    bold_red: []const u8 = "",
    bold_yellow: []const u8 = "",

    fn ansi() Palette {
        return .{
            .reset = "\x1b[0m",
            .bold = "\x1b[1m",
            .dim = "\x1b[2m",
            .red = "\x1b[31m",
            .green = "\x1b[32m",
            .yellow = "\x1b[33m",
            .bold_red = "\x1b[1;31m",
            .bold_yellow = "\x1b[1;33m",
        };
    }

    /// Colour if `file` should get escape codes, honouring `NO_COLOR` and
    /// `CLICOLOR_FORCE` the way `Io.Terminal.detect` does. Detection failure
    /// is not fatal to a test run: fall back to plain text.
    fn detect(io: Io, file: Io.File, environ: std.process.Environ) Palette {
        const no_color = environ.containsUnemptyConstant("NO_COLOR");
        const clicolor_force = environ.containsUnemptyConstant("CLICOLOR_FORCE");
        const mode = Io.Terminal.Mode.detect(io, file, no_color, clicolor_force) catch return .{};
        return if (mode == .escape_codes) .ansi() else .{};
    }
};

/// One source file's worth of tests. `first`/`count` index into `Session.order`.
const Group = struct {
    module: []const u8,
    first: usize = 0,
    count: usize = 0,
    duration_ns: u64 = 0,
    passed: usize = 0,
    skipped: usize = 0,
    failed: usize = 0,
    logged: usize = 0,
    leaked: usize = 0,
    fuzzed: usize = 0,
};

/// A fully qualified test name, split into the part identifying the file and
/// the part identifying the case.
const Name = struct {
    module: []const u8,
    leaf: []const u8,
    /// A bare `test {}` block has no name; the compiler records it as
    /// `<module>.test_0`.
    anonymous: bool,
};

const Options = struct {
    /// Substring a test name must contain to run. The compiler already applies
    /// `--test-filter` while building, so this only narrows further inside an
    /// existing binary.
    filter: ?[]const u8 = null,
    /// Suppress the tree on stdout. Failures and the exit code are unaffected.
    quiet: bool = false,
    /// Keep declaration order instead of sorting groups by path.
    unsorted: bool = false,
    /// Prefix for reconstructed source paths.
    source_root: []const u8 = "src",
    /// Fuzz corpus cache directory, from `--cache-dir`. Accepted (and
    /// currently unused: see `fuzz`) so invocations that pass it still run.
    cache_dir: ?[]const u8 = null,
};

/// Everything the run and the report need that outlives a single test.
const Session = struct {
    options: Options,
    argv: std.process.Args,
    /// argv[0], used only for the report header.
    program: []const u8 = "tests",
    environ: std.process.Environ,
    io: Io,
    gpa: std.mem.Allocator,
    /// Colours for the tree on stdout; see `err_palette` for stderr.
    palette: Palette = .{},

    /// Per-test results, indexed by position in `builtin.test_functions`.
    status: []Status,
    duration_ns: []u64,
    logged: []bool,
    /// Set when the allocator reported a leak after this test ran. Distinct
    /// from `logged`: a leak also makes the allocator complain via `std.log`,
    /// so the two usually coincide and reporting one as the other would hide
    /// which actually happened.
    leaked: []bool,
    fuzzed: []bool,

    /// Test indices reordered so each group's members sit next to each other.
    order: []u32,
    groups: []Group,
    /// Group indices in report order. Never rearranged after this point, so
    /// each group's range of `order` stays valid.
    visit: []u32,
    group_count: usize = 0,

    passed: usize = 0,
    skipped: usize = 0,
    failed: usize = 0,
    fuzz_count: usize = 0,

    /// Names the binary in the report header. A build produces one test binary
    /// per test root, so without this two consecutive reports are ambiguous.
    /// `build.zig` names them, which makes the basename useful.
    fn label(self: Session) []const u8 {
        const base = std.fs.path.basename(self.program);
        return if (base.len == 0) "tests" else base;
    }

    /// Number of tests that will actually run (after `--filter`).
    fn selected(self: *const Session) usize {
        var n: usize = 0;
        for (self.groups[0..self.group_count]) |g| n += g.count;
        return n;
    }
};

// --- entry point ------------------------------------------------------------

pub fn main(init: std.process.Init.Minimal) void {
    @disableInstrumentation();

    var fba: std.heap.FixedBufferAllocator = .init(&scratch_buffer);
    const gpa = fba.allocator();

    const args = init.args.toSlice(gpa) catch |err| {
        std.debug.print("test runner: cannot read argv: {t}\n", .{err});
        std.process.exit(2);
    };

    var options: Options = .{};
    var bad_arg: ?[]const u8 = null;
    if (parseArgs(args, &options, &bad_arg)) |done| {
        if (done) return;
    } else |err| {
        const what = switch (err) {
            error.UnknownArgument => "unrecognized argument",
            error.MissingValue => "missing value for argument",
            error.InvalidSeed => "invalid --seed value",
        };
        std.debug.print("test runner: {s}", .{what});
        if (bad_arg) |arg| std.debug.print(": {s}", .{arg});
        std.debug.print("\n(run with --help for usage)\n", .{});
        std.process.exit(2);
    }

    if (builtin.fuzz) {
        std.debug.print("test runner: -ffuzz build: fuzz tests are skipped by this simple runner (interactive fuzzing needs the stock server-protocol runner); their corpus runs in normal builds\n", .{});
    }

    var session: Session = .{
        .options = options,
        .argv = init.args,
        .program = if (args.len != 0) args[0] else "tests",
        .environ = init.environ,
        .io = Io.Threaded.global_single_threaded.io(),
        .gpa = gpa,
        .status = &.{},
        .duration_ns = &.{},
        .logged = &.{},
        .leaked = &.{},
        .fuzzed = &.{},
        .order = &.{},
        .groups = &.{},
        .visit = &.{},
    };
    initSession(&session) catch |err| {
        std.debug.print("test runner: cannot allocate the report ({t})\n", .{err});
        std.process.exit(2);
    };

    session.palette = .detect(session.io, .stdout(), session.environ);
    err_palette = .detect(session.io, .stderr(), session.environ);

    // Drawing progress into a pipe only interleaves with the build runner's own
    // output. `Progress.start` also degrades to a no-op without a terminal, so
    // this is belt and braces.
    const stderr = Io.File.stderr();
    const root = if (stderr.isTty(session.io) catch false) std.Progress.start(session.io, .{
        .root_name = "tsz",
        .estimated_total_items = session.selected(),
    }) else std.Progress.Node.none;
    defer root.end();

    runAll(&session, root);

    if (!options.quiet) {
        var stdout_buffer: [8 * 1024]u8 = undefined;
        // Streaming mode: stdout is a pipe whenever the build runner captures
        // it, where positional writes would fail or need a seek fallback.
        var stdout_file: Io.File.Writer = .initStreaming(.stdout(), session.io, &stdout_buffer);
        writeTree(&stdout_file.interface, &session) catch {};
        stdout_file.interface.flush() catch {};
    }

    if (session.failed != 0 or leak_count != 0 or total_log_count != 0) {
        std.process.exit(1);
    }
}

fn initSession(session: *Session) !void {
    const gpa = session.gpa;
    const n = builtin.test_functions.len;

    session.status = try gpa.alloc(Status, n);
    session.duration_ns = try gpa.alloc(u64, n);
    session.logged = try gpa.alloc(bool, n);
    session.leaked = try gpa.alloc(bool, n);
    session.fuzzed = try gpa.alloc(bool, n);
    session.order = try gpa.alloc(u32, n);

    // One slot per test is a loose upper bound on the group count: a group is
    // only created when a module is seen that has no group yet.
    session.groups = try gpa.alloc(Group, n);
    session.visit = try gpa.alloc(u32, n);

    buildGroups(session);
}

// --- grouping ---------------------------------------------------------------

/// Assign every selected test to a per-file group and lay `Session.order` out
/// group by group.
///
/// Two passes rather than one because a module's tests are contiguous in the
/// unfiltered list but not necessarily under `--filter`, and a single linear
/// scan would then report the same file twice. Looking the module up in the
/// group table instead merges the strays back together.
fn buildGroups(session: *Session) void {
    const gpa = session.gpa;
    const tests = builtin.test_functions;

    const group_of = gpa.alloc(u32, tests.len) catch return;
    @memset(group_of, std.math.maxInt(u32));

    var count: usize = 0;
    for (tests, 0..) |test_fn, i| {
        if (session.options.filter) |needle| {
            if (std.mem.indexOf(u8, test_fn.name, needle) == null) continue;
        }
        const module = splitName(test_fn.name).module;

        var id: ?usize = null;
        for (session.groups[0..count], 0..) |g, gi| {
            if (std.mem.eql(u8, g.module, module)) {
                id = gi;
                break;
            }
        }
        if (id == null) {
            // Cannot overflow: `groups` has one slot per test.
            id = count;
            session.groups[count] = .{ .module = module };
            count += 1;
        }
        session.groups[id.?].count += 1;
        group_of[i] = @intCast(id.?);
    }

    var cursor: usize = 0;
    for (session.groups[0..count], 0..) |*g, gi| {
        g.first = cursor;
        cursor += g.count;
        session.visit[gi] = @intCast(gi);
    }

    const filled = gpa.alloc(u32, count) catch return;
    for (session.groups[0..count], 0..) |g, gi| filled[gi] = @intCast(g.first);
    for (group_of, 0..) |id, i| {
        if (id == std.math.maxInt(u32)) continue;
        session.order[filled[id]] = @intCast(i);
        filled[id] += 1;
    }

    session.group_count = count;
    if (!session.options.unsorted and count > 1) sortGroups(session);
}

/// Alphabetical by rendered path reads better than declaration order, which is
/// only the order in which files were first referenced.
///
/// Sorts a permutation of group indices rather than the groups themselves.
/// A group's `first`/`count` describe a fixed, disjoint range of `order`, so
/// moving a group would either drag its range along or leave the range behind
/// describing different tests. Reordering indices cannot have that problem.
fn sortGroups(session: *Session) void {
    const gpa = session.gpa;
    const scratch = gpa.alloc(u8, 2 * path_buf_len) catch return;
    // Only the first `group_count` entries were ever written; the rest of the
    // allocation is uninitialized and must not be read.
    const visit = session.visit[0..session.group_count];

    // Insertion sort: group counts are in the tens, so this beats paying for a
    // general sort's setup.
    var i: usize = 1;
    while (i < visit.len) : (i += 1) {
        var j = i;
        while (j > 0) {
            const a = moduleToPath(scratch[0..path_buf_len], session.groups[visit[j - 1]].module, session.options.source_root);
            const b = moduleToPath(scratch[path_buf_len..], session.groups[visit[j]].module, session.options.source_root);
            if (std.mem.lessThan(u8, b, a)) {
                std.mem.swap(u32, &visit[j - 1], &visit[j]);
                j -= 1;
            } else break;
        }
    }
}

// --- the run ----------------------------------------------------------------

fn runAll(session: *Session, root: std.Progress.Node) void {
    const io = session.io;
    const tests = builtin.test_functions;
    const total = session.selected();

    var path_buf: [path_buf_len]u8 = undefined;
    var position: usize = 0;

    for (session.visit[0..session.group_count]) |id| {
        const group = &session.groups[id];
        const path = moduleToPath(&path_buf, group.module, session.options.source_root);

        const group_node = root.start(path, group.count);
        for (0..group.count) |k| {
            const i = session.order[group.first + k];
            const test_fn = tests[i];
            position += 1;

            const test_node = group_node.start(test_fn.name, 0);

            testing.allocator_instance = .init(std.heap.page_allocator, .{
                .canary = 0xc3a701ba,
                .check_write_after_free = true,
            });
            testing.io_instance = .init(testing.allocator, .{
                .argv0 = .init(session.argv),
                .environ = session.environ,
            });
            testing.environ = session.environ;
            testing.log_level = .warn;
            log_err_count = 0;
            is_fuzz_test = false;

            const started = Io.Clock.awake.now(io).nanoseconds;
            const outcome = test_fn.func();
            const elapsed: u64 = @intCast(@max(0, Io.Clock.awake.now(io).nanoseconds - started));

            // Same order as the stock runner: the Io instance was built on
            // `testing.allocator`, so it must be torn down while that
            // allocator is still live, and only then can leaks be counted.
            testing.io_instance.deinit();
            const leaks = testing.allocator_instance.deinit();
            if (leaks != 0) leak_count += 1;

            const status: Status = if (outcome) |_| .pass else |err| switch (err) {
                error.SkipZigTest => .skip,
                else => .fail,
            };
            const logged = log_err_count != 0;
            total_log_count += log_err_count;

            session.status[i] = status;
            session.duration_ns[i] = elapsed;
            session.logged[i] = logged;
            session.leaked[i] = leaks != 0;
            session.fuzzed[i] = is_fuzz_test;

            group.duration_ns += elapsed;
            if (logged) group.logged += 1;
            if (leaks != 0) group.leaked += 1;
            if (is_fuzz_test) {
                group.fuzzed += 1;
                session.fuzz_count += 1;
            }
            switch (status) {
                .pass => {
                    group.passed += 1;
                    session.passed += 1;
                },
                .skip => {
                    group.skipped += 1;
                    session.skipped += 1;
                },
                .fail => {
                    group.failed += 1;
                    session.failed += 1;
                },
            }

            if (status == .fail or logged or leaks != 0) {
                // Detail now, not in the summary: on a long suite a failure
                // scrolls away long before the tree arrives.
                reportOne(test_fn.name, position, total, outcome, status, logged, leaks);
            }

            test_node.end();
        }
        group_node.end();
    }
}

fn reportOne(
    name: []const u8,
    position: usize,
    total: usize,
    outcome: anyerror!void,
    status: Status,
    logged: bool,
    leaks: usize,
) void {
    const pal = err_palette;
    std.debug.print("\n{s}[{d}/{d}]{s} {s}\n", .{
        if (status == .fail) pal.bold_red else pal.bold_yellow,
        position,
        total,
        pal.reset,
        name,
    });

    if (outcome) |_| {} else |err| {
        std.debug.print("  {s}error.{s}{s}{s}{s}\n", .{ pal.red, pal.reset, pal.bold, @errorName(err), pal.reset });
        if (@errorReturnTrace()) |trace| std.debug.dumpErrorReturnTrace(trace);
    }
    // Independent of the outcome: a test can fail, log, and leak all at once,
    // and each of those is a separate thing worth saying.
    if (logged) {
        const how = if (status == .fail) "" else " without failing";
        std.debug.print("  logged {d} error(s){s}\n", .{ log_err_count, how });
    }
    if (leaks != 0) {
        std.debug.print("  {s}leaked {d} allocation(s){s}\n", .{ pal.red, leaks, pal.reset });
    }
}

// --- the tree ---------------------------------------------------------------

fn writeTree(out: *Io.Writer, session: *Session) !void {
    const pal = session.palette;
    const groups = session.groups[0..session.group_count];
    if (groups.len == 0) {
        try out.print("{s}{s}{s}  no tests\n", .{ pal.bold, session.label(), pal.reset });
        return;
    }

    var total_ns: u64 = 0;
    for (groups) |g| total_ns += g.duration_ns;

    // One buffer reused across groups: each path is rendered, measured, then
    // printed before the next one is built.
    var path_buf: [path_buf_len]u8 = undefined;
    var width: usize = 0;
    for (session.visit[0..session.group_count]) |id| {
        const g = session.groups[id];
        width = @max(width, moduleToPath(&path_buf, g.module, session.options.source_root).len);
    }

    const ran = session.passed + session.skipped + session.failed;
    try out.print("{s}{s}{s}  {s}{d} {s}{s}  {s}·{s} {d} {s}  {s}·{s}  ", .{
        pal.bold,
        session.label(),
        pal.reset,
        pal.bold,
        ran,
        if (ran == 1) "test" else "tests",
        pal.reset,
        pal.dim,
        pal.reset,
        groups.len,
        if (groups.len == 1) "file" else "files",
        pal.dim,
        pal.reset,
    });
    try out.print("{s}{d}{s} passed", .{ pal.green, session.passed, pal.reset });
    if (session.skipped != 0) {
        try out.print(", {s}{d}{s} skipped", .{ pal.yellow, session.skipped, pal.reset });
    }
    if (session.failed != 0) {
        try out.print(", {s}{d}{s} failed", .{ pal.red, session.failed, pal.reset });
    }
    try out.print("  {s}·{s}  ", .{ pal.dim, pal.reset });
    try writeDuration(out, total_ns);
    try out.writeByte('\n');

    for (session.visit[0..session.group_count], 0..) |id, gi| {
        const g = session.groups[id];
        const last_group = gi + 1 == session.group_count;
        const path = moduleToPath(&path_buf, g.module, session.options.source_root);

        try out.print("{s}{s}{s}{s} ", .{ if (last_group) "└─ " else "├─ ", pal.bold, path, pal.reset });
        try pad(out, width - path.len);
        try out.print("  {s}{d: >3}{s} {s}  ", .{
            pal.dim,
            g.count,
            pal.reset,
            if (g.count == 1) "test " else "tests",
        });
        try writeDuration(out, g.duration_ns);
        if (g.failed != 0) try out.print("   {s}{d} failed{s}", .{ pal.bold_red, g.failed, pal.reset });
        if (g.skipped != 0) try out.print("   {s}{d} skipped{s}", .{ pal.bold_yellow, g.skipped, pal.reset });
        if (g.logged != 0) try out.print("   {s}{d} logged{s}", .{ pal.bold_yellow, g.logged, pal.reset });
        if (g.leaked != 0) try out.print("   {s}{d} leaked{s}", .{ pal.bold_red, g.leaked, pal.reset });
        if (g.fuzzed != 0) try out.print("   {s}{d} fuzz{s}", .{ pal.dim, g.fuzzed, pal.reset });
        try out.writeByte('\n');

        const branch = if (last_group) "   " else "│  ";
        for (0..g.count) |k| {
            const i = session.order[g.first + k];
            const last_test = k + 1 == g.count;

            try out.print("{s}{s}{s}{s}{s} ", .{
                branch,
                if (last_test) "└─ " else "├─ ",
                statusColor(session.status[i], pal),
                session.status[i].glyph(),
                pal.reset,
            });
            try writeLeaf(out, leafLabel(builtin.test_functions[i].name));
            if (session.status[i] == .fail) try out.print("  {s}failed{s}", .{ pal.red, pal.reset });
            if (session.logged[i]) try out.print("  {s}logged{s}", .{ pal.yellow, pal.reset });
            if (session.leaked[i]) try out.print("  {s}leaked{s}", .{ pal.red, pal.reset });
            if (session.fuzzed[i]) try out.print("  {s}fuzz{s}", .{ pal.dim, pal.reset });
            if (session.duration_ns[i] >= show_duration_above_ns) {
                try out.print("  {s}", .{pal.dim});
                try writeDuration(out, session.duration_ns[i]);
                try out.writeAll(pal.reset);
            }
            try out.writeByte('\n');
        }
    }

    if (leak_count != 0) {
        try out.print("\n{s}{d} test(s) leaked memory{s}\n", .{ pal.red, leak_count, pal.reset });
    }
    if (total_log_count != 0) {
        try out.print("\n{s}{d} error log(s) across the run{s}\n", .{ pal.yellow, total_log_count, pal.reset });
    }
    if (session.fuzz_count != 0) {
        try out.print("\n{s}{d} fuzz test(s) found{s}\n", .{ pal.dim, session.fuzz_count, pal.reset });
    }
    if (session.failed != 0) {
        try out.print("\n{s}Failure detail is on stderr, above.{s}\n", .{ pal.dim, pal.reset });
    }
}

fn statusColor(s: Status, pal: Palette) []const u8 {
    return switch (s) {
        .pass => pal.green,
        .skip => pal.yellow,
        .fail => pal.red,
    };
}

fn writeLeaf(out: *Io.Writer, label: []const u8) !void {
    if (label.len <= max_leaf_columns) return out.writeAll(label);
    // Cut on a codepoint boundary rather than mid-sequence.
    var cut: usize = max_leaf_columns;
    while (cut > 0 and label[cut] & 0xc0 == 0x80) cut -= 1;
    try out.writeAll(label[0..cut]);
    try out.writeAll("…");
}

fn writeDuration(out: *Io.Writer, ns: u64) !void {
    const f: f64 = @floatFromInt(ns);
    if (ns < std.time.ns_per_us) {
        try out.print("{d:.0} ns", .{f});
    } else if (ns < std.time.ns_per_ms) {
        try out.print("{d:.1} us", .{f / @as(f64, std.time.ns_per_us)});
    } else if (ns < std.time.ns_per_s) {
        try out.print("{d:.2} ms", .{f / @as(f64, std.time.ns_per_ms)});
    } else {
        try out.print("{d:.2} s", .{f / @as(f64, std.time.ns_per_s)});
    }
}

// --- name plumbing ----------------------------------------------------------

fn splitName(name: []const u8) Name {
    if (std.mem.indexOf(u8, name, ".test.")) |i| {
        return .{ .module = name[0..i], .leaf = name[i + ".test.".len ..], .anonymous = false };
    }
    if (std.mem.lastIndexOf(u8, name, ".test_")) |i| {
        return .{ .module = name[0..i], .leaf = "", .anonymous = true };
    }
    return .{ .module = name, .leaf = name, .anonymous = true };
}

fn leafLabel(name: []const u8) []const u8 {
    const n = splitName(name);
    return if (n.anonymous) "(anonymous test block)" else n.leaf;
}

/// Turn a declaration path into the source path it came from.
///
/// Zig names a test after the *declaration* containing it, not after a file, so
/// this is a reconstruction and only as good as the layout convention it
/// assumes: the first segment is a package directory and the second is the file
/// inside it (`core.version` -> `core/version.zig`), and a lone segment is a
/// file at the root (`root` -> `root.zig`).
///
/// That holds here because each `src/<pkg>/root.zig` re-exports its siblings,
/// so the declaration path and the file path agree segment for segment. It
/// would need revisiting if a test moved inside a nested block, or if a module
/// were reached under a name other than its directory.
fn moduleToPath(buf: []u8, module: []const u8, source_root: []const u8) []const u8 {
    var stream = Io.Writer.fixed(buf);
    // Tolerate "" (paths are already relative to the root) and a trailing
    // separator, so `--source-root=src/` renders `src/core/...`, not
    // `src//core/...`.
    var root = source_root;
    while (root.len > 0 and root[root.len - 1] == '/') root = root[0 .. root.len - 1];
    if (root.len > 0) stream.print("{s}/", .{root}) catch return module;
    // Every segment but the last is a directory; the last is the file.
    var rest = module;
    while (std.mem.indexOfScalar(u8, rest, '.')) |i| {
        stream.writeAll(rest[0..i]) catch return module;
        stream.writeAll("/") catch return module;
        rest = rest[i + 1 ..];
    }
    stream.print("{s}.zig", .{rest}) catch return module;
    return stream.buffered();
}

fn pad(out: *Io.Writer, n: usize) !void {
    for (0..n) |_| try out.writeByte(' ');
}

// --- logging ----------------------------------------------------------------

pub fn log(
    comptime message_level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (@backingInt(message_level) <= @backingInt(std.log.Level.err)) {
        log_err_count +|= 1;
    }
    if (@backingInt(message_level) <= @backingInt(testing.log_level)) {
        std.debug.print(
            "[" ++ @tagName(scope) ++ "] (" ++ @tagName(message_level) ++ "): " ++ format ++ "\n",
            args,
        );
    }
}

// --- fuzzing ----------------------------------------------------------------

/// Entry point for `std.testing.fuzz`, which delegates here (the root file)
/// since Zig 0.15-ish. Without this function in a custom runner, any test
/// using `std.testing.fuzz` fails to compile with "root source file has no
/// member named 'fuzz'".
///
/// In a normal build each fuzz test runs its corpus plus one empty-input
/// smoke test, so fuzz tests double as regression tests.
///
/// In a `-ffuzz` build this is a no-op (apart from marking the test). Driving
/// the fuzzer interactively requires the `std.zig.Server` protocol — the
/// runtime loops until the build runner sends it a limit, and calls back into
/// `runner_*` exports that only a server-mode runner provides. A `.simple`
/// runner cannot do that, which is the same tradeoff the stock runner makes
/// for its simple-mode backends (`mainSimple` skips fuzzing). Use the stock
/// runner for interactive fuzz sessions; use this one for the tree report.
pub fn fuzz(
    context: anytype,
    comptime testOne: fn (context: @TypeOf(context), *std.testing.Smith) anyerror!void,
    options: testing.FuzzInputOptions,
) anyerror!void {
    @disableInstrumentation();

    // Smoke test to ensure the test did not use conditional compilation here
    // to contradict itself by appearing non-fuzz in a fuzz build.
    is_fuzz_test = true;

    if (log_err_count != 0) @panic("error logs detected");

    if (builtin.fuzz) return;

    // Not a fuzz build: the corpus is the regression suite.
    for (options.corpus) |input| {
        var smith: testing.Smith = .{ .in = input };
        try testOne(context, &smith);
    }

    // In case there is no provided corpus, also use an empty string as a
    // smoke test.
    var smith: testing.Smith = .{ .in = "" };
    try testOne(context, &smith);
}

// --- arguments --------------------------------------------------------------

const ParseError = error{ UnknownArgument, MissingValue, InvalidSeed };

/// Parses runner arguments. Both `--flag value` and `--flag=value` forms are
/// accepted for value flags, and `--seed` / `--cache-dir` (which `zig test`
/// passes to a custom runner) are consumed rather than rejected. On error,
/// `*bad_arg` receives the offending argument (or value) for the message.
fn parseArgs(args: []const []const u8, options: *Options, bad_arg: *?[]const u8) ParseError!bool {
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            printUsage();
            return true;
        } else if (std.mem.eql(u8, arg, "--quiet") or std.mem.eql(u8, arg, "-q")) {
            options.quiet = true;
        } else if (std.mem.eql(u8, arg, "--unsorted")) {
            options.unsorted = true;
        } else if (std.mem.eql(u8, arg, "--filter") or std.mem.eql(u8, arg, "--source-root") or
            std.mem.eql(u8, arg, "--seed") or std.mem.eql(u8, arg, "--cache-dir"))
        {
            i += 1;
            if (i >= args.len) {
                bad_arg.* = arg;
                return error.MissingValue;
            }
            const value = args[i];
            if (std.mem.eql(u8, arg, "--filter")) {
                options.filter = value;
            } else if (std.mem.eql(u8, arg, "--source-root")) {
                options.source_root = value;
            } else if (std.mem.eql(u8, arg, "--cache-dir")) {
                options.cache_dir = value;
            } else {
                testing.random_seed = std.fmt.parseUnsigned(u32, value, 0) catch {
                    bad_arg.* = value;
                    return error.InvalidSeed;
                };
            }
        } else if (std.mem.startsWith(u8, arg, "--filter=")) {
            options.filter = arg["--filter=".len..];
        } else if (std.mem.startsWith(u8, arg, "--source-root=")) {
            options.source_root = arg["--source-root=".len..];
        } else if (std.mem.startsWith(u8, arg, "--seed=")) {
            const value = arg["--seed=".len..];
            testing.random_seed = std.fmt.parseUnsigned(u32, value, 0) catch {
                bad_arg.* = value;
                return error.InvalidSeed;
            };
        } else if (std.mem.startsWith(u8, arg, "--cache-dir=")) {
            options.cache_dir = arg["--cache-dir=".len..];
        } else if (std.mem.eql(u8, arg, "--listen=-")) {
            // The build runner adds this when it wants the server protocol.
            // Accepted so such an invocation still reports instead of exiting on
            // an unknown argument. This runner is selected with
            // `mode = .simple`, which keeps the build runner out of that mode.
        } else {
            bad_arg.* = arg;
            return error.UnknownArgument;
        }
    }
    return false;
}

fn printUsage() void {
    std.debug.print(
        \\usage: <test binary> [options]
        \\
        \\  --filter <text>      only run tests whose name contains <text>
        \\  --source-root <dir>  path prefix for reconstructed file paths (default: src)
        \\  --unsorted           keep declaration order instead of sorting by path
        \\  -q, --quiet          suppress the tree on stdout
        \\  -h, --help           print this message
        \\
        \\`zig test` also passes --seed=<n> and --cache-dir=<path>; both are
        \\accepted (the seed becomes std.testing.random_seed).
        \\
    , .{});
}
