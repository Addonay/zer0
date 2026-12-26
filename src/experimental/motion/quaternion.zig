//! Unit quaternions, shortest-arc SLERP/NLERP, angular-velocity spring solver,
//! and 3D transform spring for perspective cards, orbital handles, and spatial UI.
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const tolerances = @import("../../motion/tolerances.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");

pub const Quat = struct {
    x: f64 = 0,
    y: f64 = 0,
    z: f64 = 0,
    w: f64 = 1,

    pub const identity: Quat = .{ .x = 0, .y = 0, .z = 0, .w = 1 };

    pub fn fromAxisAngle(ax: f64, ay: f64, az: f64, angle_rad: f64) Quat {
        const len = @sqrt(ax * ax + ay * ay + az * az);
        if (len <= 1e-12 or !std.math.isFinite(angle_rad)) return identity;
        const half = angle_rad * 0.5;
        const s = @sin(half) / len;
        return .{ .x = ax * s, .y = ay * s, .z = az * s, .w = @cos(half) };
    }

    pub fn fromEulerXYZ(rx: f64, ry: f64, rz: f64) Quat {
        const qx = fromAxisAngle(1, 0, 0, rx);
        const qy = fromAxisAngle(0, 1, 0, ry);
        const qz = fromAxisAngle(0, 0, 1, rz);
        return qz.mul(qy).mul(qx).normalize();
    }

    pub fn dot(a: Quat, b: Quat) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    }

    pub fn negate(self: Quat) Quat {
        return .{ .x = -self.x, .y = -self.y, .z = -self.z, .w = -self.w };
    }

    pub fn conjugate(self: Quat) Quat {
        return .{ .x = -self.x, .y = -self.y, .z = -self.z, .w = self.w };
    }

    pub fn normalize(self: Quat) Quat {
        const n = @sqrt(self.dot(self));
        if (n <= 1e-12 or !std.math.isFinite(n)) return identity;
        return .{ .x = self.x / n, .y = self.y / n, .z = self.z / n, .w = self.w / n };
    }

    pub fn mul(a: Quat, b: Quat) Quat {
        return .{
            .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        };
    }

    pub fn rotateVec(self: Quat, vx: f64, vy: f64, vz: f64) [3]f64 {
        const p: Quat = .{ .x = vx, .y = vy, .z = vz, .w = 0 };
        const r = self.mul(p).mul(self.conjugate());
        return .{ r.x, r.y, r.z };
    }

    pub fn angleBetween(a: Quat, b: Quat) f64 {
        const d = std.math.clamp(@abs(a.normalize().dot(b.normalize())), 0.0, 1.0);
        return 2.0 * std.math.acos(d);
    }

    /// Shortest-arc normalized linear interpolation (fast, constant hemisphere).
    pub fn nlerp(a: Quat, b: Quat, t: f64) Quat {
        const na = a.normalize();
        var nb = b.normalize();
        if (na.dot(nb) < 0) nb = nb.negate();
        const u = std.math.clamp(t, 0.0, 1.0);
        return (Quat{
            .x = na.x + (nb.x - na.x) * u,
            .y = na.y + (nb.y - na.y) * u,
            .z = na.z + (nb.z - na.z) * u,
            .w = na.w + (nb.w - na.w) * u,
        }).normalize();
    }

    /// Shortest-arc spherical linear interpolation falling back to NLERP near dot=1.
    pub fn slerp(a: Quat, b: Quat, t: f64) Quat {
        const na = a.normalize();
        var nb = b.normalize();
        var cos_theta = na.dot(nb);
        if (cos_theta < 0) {
            nb = nb.negate();
            cos_theta = -cos_theta;
        }
        if (cos_theta > 0.9995) return nlerp(na, nb, t);
        const theta = std.math.acos(std.math.clamp(cos_theta, -1.0, 1.0));
        const sin_theta = @sin(theta);
        const u = std.math.clamp(t, 0.0, 1.0);
        const w0 = @sin((1.0 - u) * theta) / sin_theta;
        const w1 = @sin(u * theta) / sin_theta;
        return (Quat{
            .x = na.x * w0 + nb.x * w1,
            .y = na.y * w0 + nb.y * w1,
            .z = na.z * w0 + nb.z * w1,
            .w = na.w * w0 + nb.w * w1,
        }).normalize();
    }

    /// Convert to column-major 4x4 rotation matrix.
    pub fn toMat4(self: Quat) [16]f64 {
        const q = self.normalize();
        const xx = q.x * q.x;
        const yy = q.y * q.y;
        const zz = q.z * q.z;
        const xy = q.x * q.y;
        const xz = q.x * q.z;
        const yz = q.y * q.z;
        const wx = q.w * q.x;
        const wy = q.w * q.y;
        const wz = q.w * q.z;
        return .{
            1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz),       2.0 * (xz - wy),       0.0,
            2.0 * (xy - wz),       1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx),       0.0,
            2.0 * (xz + wy),       2.0 * (yz - wx),       1.0 - 2.0 * (xx + yy), 0.0,
            0.0,                   0.0,                   0.0,                   1.0,
        };
    }

    /// Logarithm map to axis-angle rotation vector in `R^3`.
    pub fn toRotVec(self: Quat) [3]f64 {
        var q = self.normalize();
        if (q.w < 0) q = q.negate();
        const v_norm = @sqrt(q.x * q.x + q.y * q.y + q.z * q.z);
        if (v_norm <= 1e-10) return .{ 2.0 * q.x, 2.0 * q.y, 2.0 * q.z };
        const angle = 2.0 * std.math.atan2(v_norm, q.w);
        const s = angle / v_norm;
        return .{ q.x * s, q.y * s, q.z * s };
    }

    pub fn fromRotVec(rv: [3]f64) Quat {
        const angle = @sqrt(rv[0] * rv[0] + rv[1] * rv[1] + rv[2] * rv[2]);
        if (angle <= 1e-10) return (Quat{ .x = 0.5 * rv[0], .y = 0.5 * rv[1], .z = 0.5 * rv[2], .w = 1.0 }).normalize();
        return fromAxisAngle(rv[0] / angle, rv[1] / angle, rv[2] / angle, angle);
    }
};

/// Analytic tangent-space quaternion spring preserving angular velocity across retargets.
pub const SpringQuat = struct {
    current: Quat = Quat.identity,
    target: Quat = Quat.identity,
    params: spring_params.SpringParams,
    omega_vec: [3]spring_solver.AnalyticSpring,
    settled: bool = true,

    pub fn init(initial: Quat, target: Quat, params: spring_params.SpringParams) errors.Error!SpringQuat {
        try params.validate();
        const ci = initial.normalize();
        const ti = target.normalize();
        const rel = ti.mul(ci.conjugate()).toRotVec();
        var axes: [3]spring_solver.AnalyticSpring = undefined;
        inline for (0..3) |i| {
            axes[i] = try spring_solver.AnalyticSpring.init(rel[i], 0.0, params, tolerances.Tolerance.radians);
        }
        return .{
            .current = ci,
            .target = ti,
            .params = params,
            .omega_vec = axes,
            .settled = ci.angleBetween(ti) <= tolerances.Tolerance.radians.position,
        };
    }

    pub fn retarget(self: *SpringQuat, new_target: Quat) errors.Error!void {
        const ti = new_target.normalize();
        const rel = ti.mul(self.current.conjugate()).toRotVec();
        self.target = ti;
        inline for (0..3) |i| {
            const v = self.omega_vec[i].velocity;
            self.omega_vec[i].position = rel[i];
            self.omega_vec[i].target = 0.0;
            self.omega_vec[i].velocity = v;
            self.omega_vec[i].settled = tolerances.Tolerance.radians.isSettled(rel[i], 0.0, v);
        }
        self.settled = self.omega_vec[0].settled and self.omega_vec[1].settled and self.omega_vec[2].settled;
    }

    pub fn advanceDt(self: *SpringQuat, dt_s: f64) errors.Error!bool {
        if (self.settled) return false;
        var all_settled = true;
        var rel: [3]f64 = undefined;
        inline for (0..3) |i| {
            const s = try self.omega_vec[i].advanceDt(dt_s);
            rel[i] = s.position;
            if (!s.settled) all_settled = false;
        }
        if (all_settled) {
            self.current = self.target;
            self.settled = true;
            return false;
        }
        // Apply remaining relative rotation back from target so endpoint is exact.
        self.current = Quat.fromRotVec(rel).conjugate().mul(self.target).normalize();
        return true;
    }
};

test "quaternion slerp takes shortest arc, rotates accurately, and SpringQuat settles cleanly" {
    const a = Quat.fromAxisAngle(0, 1, 0, 0.1);
    const b = Quat.fromAxisAngle(0, 1, 0, std.math.tau - 0.1);
    const mid = Quat.slerp(a, b, 0.5);
    // Midpoint across wrap-around lies right near angle 0 (identity).
    try std.testing.expect(mid.angleBetween(Quat.identity) < 1e-6);

    const rot_z90 = Quat.fromAxisAngle(0, 0, 1, std.math.pi * 0.5);
    const v = rot_z90.rotateVec(1, 0, 0);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), v[0], 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), v[1], 1e-9);

    const p = try spring_params.SpringParams.response(0.25, 0.15);
    var sq = try SpringQuat.init(Quat.identity, Quat.fromEulerXYZ(0.3, -0.5, 0.8), p);
    for (0..180) |_| _ = try sq.advanceDt(1.0 / 60.0);
    try std.testing.expect(sq.settled);
    try std.testing.expect(sq.current.angleBetween(sq.target) < 1e-3);
}
