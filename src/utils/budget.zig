//! Budget accounting for caches and staging buffers. Soft pressure asks for
//! eviction, hard pressure refuses new work.
const std = @import("std");

pub const Budget = struct {
    soft_limit: usize,
    hard_limit: usize,
    used: usize = 0,
    peak: usize = 0,
    denied: usize = 0,

    pub const Error = error{BudgetExceeded};
    pub const Level = enum { normal, soft, hard };

    pub fn init(soft_limit: usize, hard_limit: usize) Budget {
        std.debug.assert(soft_limit <= hard_limit);
        return .{ .soft_limit = soft_limit, .hard_limit = hard_limit };
    }

    pub fn level(self: *const Budget, additional: usize) Level {
        const next = self.used +| additional;
        if (next > self.hard_limit) return .hard;
        if (next > self.soft_limit) return .soft;
        return .normal;
    }

    pub fn admits(self: *const Budget, amount: usize) bool {
        return amount <= self.hard_limit -| self.used;
    }

    pub fn headroom(self: *const Budget) usize {
        return self.hard_limit -| self.used;
    }

    pub fn utilization(self: *const Budget) f32 {
        if (self.hard_limit == 0) return 0;
        return @as(f32, @floatFromInt(self.used)) / @as(f32, @floatFromInt(self.hard_limit));
    }

    pub fn charge(self: *Budget, amount: usize) Error!void {
        if (!self.admits(amount)) {
            self.denied += 1;
            return error.BudgetExceeded;
        }
        self.used += amount;
        self.peak = @max(self.peak, self.used);
    }

    /// Reserve and return an RAII handle. The reservation owns its amount
    /// until released.
    pub fn reserve(self: *Budget, amount: usize) Error!Reservation {
        try self.charge(amount);
        return .{ .budget = self, .amount = amount };
    }

    pub fn release(self: *Budget, amount: usize) void {
        std.debug.assert(amount <= self.used);
        self.used -= amount;
    }

    pub fn setLimits(self: *Budget, soft_limit: usize, hard_limit: usize) void {
        std.debug.assert(soft_limit <= hard_limit);
        self.soft_limit = soft_limit;
        self.hard_limit = hard_limit;
    }

    pub const Reservation = struct {
        budget: *Budget,
        amount: usize,

        pub fn release(self: Reservation) void {
            self.budget.release(self.amount);
        }
    };
};

test "budget pressure levels and reservations" {
    var budget = Budget.init(100, 200);
    try std.testing.expectEqual(Budget.Level.normal, budget.level(50));
    try std.testing.expectEqual(Budget.Level.soft, budget.level(150));
    try std.testing.expectEqual(Budget.Level.hard, budget.level(250));

    const reservation = try budget.reserve(120);
    try std.testing.expectEqual(@as(usize, 120), budget.used);
    try std.testing.expectEqual(Budget.Level.soft, budget.level(1));
    try std.testing.expectEqual(@as(usize, 80), budget.headroom());
    try std.testing.expectError(error.BudgetExceeded, budget.reserve(81));
    try std.testing.expectEqual(@as(usize, 1), budget.denied);
    reservation.release();
    try std.testing.expectEqual(@as(usize, 0), budget.used);
    try std.testing.expectEqual(@as(usize, 120), budget.peak);

    budget.setLimits(10, 20);
    try std.testing.expectEqual(Budget.Level.hard, budget.level(21));
    try std.testing.expect(@abs(budget.utilization() - 0) < 1e-6);
}
