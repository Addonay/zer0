// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const base = @import("base.zig");
const LossyValueU16 = base.LossyValueU16;
const LossyValueU32 = base.LossyValueU32;
const MultiplyU64Output = base.MultiplyU64Output;
const ResultF64 = base.ResultF64;
const ResultI64 = base.ResultI64;
const ResultU64 = base.ResultU64;
const Status = base.Status;
const TransformOutput = base.TransformOutput;
const Utf8NextOutput = base.Utf8NextOutput;
const byteDistance = base.byteDistance;
const emptyConstPtr = base.emptyConstPtr;
const emptyMutPtr = base.emptyMutPtr;
const makeUtf8NextOutput = base.makeUtf8NextOutput;
const multiplyU64 = base.multiplyU64;
const peekU16BE = base.peekU16BE;
const peekU16LE = base.peekU16LE;
const peekU24BE = base.peekU24BE;
const peekU24LE = base.peekU24LE;
const peekU32LE = base.peekU32LE;
const peekU8 = base.peekU8;
const pokeU24LE = base.pokeU24LE;
const pokeU32LE = base.pokeU32LE;
const ptrAddSigned = base.ptrAddSigned;
const ptrDiffU8 = base.ptrDiffU8;

const HighPrecDec = struct {
    num_digits: u32 = 0,
    decimal_point: i32 = 0,
    negative: bool = false,
    truncated: bool = false,
    digits: [800]u8 = @splat(0),

    fn trim(h: *HighPrecDec) void {
        while ((h.num_digits > 0) and (@as(i32, h.digits[@as(usize, @intCast(h.num_digits -% 1))]) == 0)) {
            h.num_digits -%= 1;
        }
    }

    fn assign(h: *HighPrecDec, arg_x: u64, negative: bool) void {
        var x: u64 = arg_x;
        var n: u32 = 0;
        if (x > 0) {
            var buf: [40]u8 = @splat(0);
            var ptr: [*]u8 = buf[20..].ptr;
            while (true) {
                const remaining: u64 = x / 10;
                x -%= remaining *% 10;
                ptr -= 1;
                ptr[0] = @as(u8, @truncate(x));
                n +%= 1;
                x = remaining;
                if (!(x > 0)) break;
            }
            @memcpy(h.digits[0..20], ptr[0..20]);
        }
        h.num_digits = n;
        h.decimal_point = @as(i32, @bitCast(n));
        h.negative = negative;
        h.truncated = false;
        h.trim();
    }

    fn parse(h: *HighPrecDec, s: []const u8, options: u32) Status {
        var p: [*]const u8 = emptyConstPtr(u8);
        var q: [*]const u8 = emptyConstPtr(u8);
        var nd: u32 = 0;
        var dp: i32 = 0;
        var no_digits_before_separator: bool = false;
        sw: switch (@as(u32, 900)) {
            900 => {
                h.num_digits = 0;
                h.decimal_point = 0;
                h.negative = false;
                h.truncated = false;
                p = s.ptr;
                q = s.ptr + s.len;
                if ((options & 2) != 0) {
                    while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                }
                if (@intFromPtr(p) >= @intFromPtr(q)) {
                    return Status.error_bad_argument;
                }
                __do_1: {
                    if ((@as(i32, p[0]) == '+')) {
                        p += 1;
                    } else if ((@as(i32, p[0]) == '-')) {
                        h.negative = true;
                        p += 1;
                    } else {
                        break :__do_1;
                    }
                    if ((options & 2) != 0) {
                        while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                    }
                    if (@intFromPtr(p) >= @intFromPtr(q)) {
                        return Status.error_bad_argument;
                    }
                }
                nd = 0;
                dp = 0;
                no_digits_before_separator = false;
                if ((('0' == @as(i32, p[0])) and !((options & 1) != 0))) {
                    p += 1;
                    while (true) : (p += 1) {
                        if (@intFromPtr(p) >= @intFromPtr(q)) {
                            continue :sw 1000;
                        } else if ((@as(i32, p[0]) == (if (((options & 16) != 0)) @as(i32, ',') else '.'))) {
                            p += 1;
                            continue :sw 1001;
                        } else if (((@as(i32, p[0]) == 'E') or (@as(i32, p[0]) == 'e'))) {
                            p += 1;
                            continue :sw 1002;
                        } else if (((@as(i32, p[0]) != '_') or !((options & 2) != 0))) {
                            return Status.error_bad_argument;
                        }
                    }
                } else if ((('0' <= @as(i32, p[0])) and (@as(i32, p[0]) <= '9'))) {
                    if ((@as(i32, p[0]) == '0')) {
                        while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '0'))) : (p += 1) {}
                    } else {
                        const previous_2 = nd;
                        nd +%= 1;
                        h.digits[@intCast(previous_2)] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))));
                        dp = @as(i32, @bitCast(nd));
                        p += 1;
                    }
                    while (true) : (p += 1) {
                        if (@intFromPtr(p) >= @intFromPtr(q)) {
                            continue :sw 1000;
                        } else if ((('0' <= @as(i32, p[0])) and (@as(i32, p[0]) <= '9'))) {
                            if (nd < 800) {
                                const previous_3 = nd;
                                nd +%= 1;
                                h.digits[@intCast(previous_3)] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))));
                                dp = @as(i32, @bitCast(nd));
                            } else {
                                dp += 1;
                                if (('0' != @as(i32, p[0]))) {
                                    h.truncated = true;
                                }
                            }
                        } else if ((@as(i32, p[0]) == (if (((options & 16) != 0)) @as(i32, ',') else '.'))) {
                            p += 1;
                            continue :sw 1001;
                        } else if (((@as(i32, p[0]) == 'E') or (@as(i32, p[0]) == 'e'))) {
                            p += 1;
                            continue :sw 1002;
                        } else if (((@as(i32, p[0]) != '_') or !((options & 2) != 0))) {
                            return Status.error_bad_argument;
                        }
                    }
                } else if ((@as(i32, p[0]) == (if (((options & 16) != 0)) @as(i32, ',') else '.'))) {
                    p += 1;
                    no_digits_before_separator = true;
                } else {
                    return Status.error_bad_argument;
                }
                continue :sw 1001;
            },
            1000 => {
                if (p != q) {
                    return Status.error_bad_argument;
                }
                h.num_digits = nd;
                if (nd == 0) {
                    if (no_digits_before_separator) {
                        return Status.error_bad_argument;
                    }
                    h.decimal_point = 0;
                } else if (dp < -2047) {
                    h.decimal_point = -2047 - 1;
                } else if (dp > 2047) {
                    h.decimal_point = 2047 + 1;
                } else {
                    h.decimal_point = dp;
                }
                h.trim();
                return Status.ok;
            },
            1001 => {
                while (true) : (p += 1) {
                    if (@intFromPtr(p) >= @intFromPtr(q)) {
                        continue :sw 1000;
                    } else if (('0' == @as(i32, p[0]))) {
                        if (nd == 0) {
                            dp -= 1;
                        } else if (nd < 800) {
                            const previous_4 = nd;
                            nd +%= 1;
                            h.digits[@intCast(previous_4)] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))));
                        }
                    } else if ((('0' < @as(i32, p[0])) and (@as(i32, p[0]) <= '9'))) {
                        if (nd < 800) {
                            const previous_5 = nd;
                            nd +%= 1;
                            h.digits[@intCast(previous_5)] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))));
                        } else {
                            h.truncated = true;
                        }
                    } else if (((@as(i32, p[0]) == 'E') or (@as(i32, p[0]) == 'e'))) {
                        p += 1;
                        continue :sw 1002;
                    } else if (((@as(i32, p[0]) != '_') or !((options & 2) != 0))) {
                        return Status.error_bad_argument;
                    }
                }
                continue :sw 1002;
            },
            1002 => {
                if ((options & 2) != 0) {
                    while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                }
                if (@intFromPtr(p) >= @intFromPtr(q)) {
                    return Status.error_bad_argument;
                }
                var exp_sign: i32 = 1;
                if ((@as(i32, p[0]) == '+')) {
                    p += 1;
                } else if ((@as(i32, p[0]) == '-')) {
                    exp_sign = -1;
                    p += 1;
                }
                const exp_large: i32 = @as(i32, 1) << 24;
                var exp: i32 = 0;
                var saw_exp_digits: bool = false;
                while (@intFromPtr(p) < @intFromPtr(q)) : (p += 1) {
                    if (((@as(i32, p[0]) == '_') and ((options & 2) != 0))) {} else if ((('0' <= @as(i32, p[0])) and (@as(i32, p[0]) <= '9'))) {
                        saw_exp_digits = true;
                        if (exp < exp_large) {
                            exp = ((10 * exp) + (@as(i32, p[0]) - '0'));
                        }
                    } else {
                        break;
                    }
                }
                if (!saw_exp_digits) {
                    return Status.error_bad_argument;
                }
                dp += exp_sign * exp;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn lshiftNumNewDigits(h: *HighPrecDec, arg_shift: u32) u32 {
        var shift: u32 = arg_shift;
        shift &= 63;
        const x_a: u32 = @as(u32, hpd_left_shift[@intCast(shift)]);
        const x_b: u32 = @as(u32, hpd_left_shift[@as(usize, @intCast(shift +% 1))]);
        const num_new_digits: u32 = x_a >> 11;
        const pow5_a: u32 = 2047 & x_a;
        const pow5_b: u32 = 2047 & x_b;
        const pow5: [*]const u8 = powers_of_5[@as(usize, @intCast(pow5_a))..].ptr;
        var i: u32 = 0;
        const n: u32 = pow5_b -% pow5_a;
        while (i < n) : (i +%= 1) {
            if (i >= h.num_digits) {
                return num_new_digits -% 1;
            } else if (@as(i32, h.digits[@intCast(i)]) == @as(i32, pow5[@intCast(i)])) {
                continue;
            } else if (@as(i32, h.digits[@intCast(i)]) < @as(i32, pow5[@intCast(i)])) {
                return num_new_digits -% 1;
            } else {
                return num_new_digits;
            }
        }
        return num_new_digits;
    }

    fn roundedInteger(h: *HighPrecDec) u64 {
        if ((h.num_digits == 0) or (h.decimal_point < 0)) {
            return 0;
        } else if (h.decimal_point > 18) {
            return 18446744073709551615;
        }
        const dp: u32 = @as(u32, @bitCast(h.decimal_point));
        var n: u64 = 0;
        var i: u32 = 0;
        while (i < dp) : (i +%= 1) {
            n = (10 *% n) +% @as(u64, @bitCast(@as(i64, (if (i < h.num_digits) @as(i32, h.digits[@intCast(i)]) else 0))));
        }
        var round_up: bool = false;
        if (dp < h.num_digits) {
            round_up = @as(i32, h.digits[@intCast(dp)]) >= 5;
            if ((@as(i32, h.digits[@intCast(dp)]) == 5) and ((dp +% 1) == h.num_digits)) {
                round_up = h.truncated or ((dp > 0) and ((1 & @as(i32, h.digits[@as(usize, @intCast(dp -% 1))])) != 0));
            }
        }
        if (round_up) {
            n +%= 1;
        }
        return n;
    }

    fn smallLshift(h: *HighPrecDec, shift: u32) void {
        if (h.num_digits == 0) {
            return;
        }
        const num_new_digits: u32 = h.lshiftNumNewDigits(shift);
        var rx: u32 = h.num_digits -% 1;
        var wx: u32 = (h.num_digits -% 1) +% num_new_digits;
        var n: u64 = 0;
        while ((@as(i32, @bitCast(rx))) >= 0) {
            n +%= (@as(u64, h.digits[@intCast(rx)])) << @intCast(shift);
            const quo: u64 = n / 10;
            const rem: u64 = n -% (10 *% quo);
            if (wx < 800) {
                h.digits[@intCast(wx)] = @as(u8, @truncate(rem));
            } else if (rem > 0) {
                h.truncated = true;
            }
            n = quo;
            wx -%= 1;
            rx -%= 1;
        }
        while (n > 0) {
            const quo_1: u64 = n / 10;
            const rem_1: u64 = n -% (10 *% quo_1);
            if (wx < 800) {
                h.digits[@intCast(wx)] = @as(u8, @truncate(rem_1));
            } else if (rem_1 > 0) {
                h.truncated = true;
            }
            n = quo_1;
            wx -%= 1;
        }
        h.num_digits +%= num_new_digits;
        if (h.num_digits > 800) {
            h.num_digits = 800;
        }
        h.decimal_point += @as(i32, @bitCast(num_new_digits));
        h.trim();
    }

    fn smallRshift(h: *HighPrecDec, shift: u32) void {
        var rx: u32 = 0;
        var wx: u32 = 0;
        var n: u64 = 0;
        while ((n >> @intCast(shift)) == 0) {
            if (rx < h.num_digits) {
                const previous_1 = rx;
                rx +%= 1;
                n = (10 *% n) +% @as(u64, h.digits[@intCast(previous_1)]);
            } else if (n == 0) {
                return;
            } else {
                while ((n >> @intCast(shift)) == 0) {
                    n = 10 *% n;
                    rx +%= 1;
                }
                break;
            }
        }
        h.decimal_point -= @as(i32, @bitCast(rx -% 1));
        if (h.decimal_point < -2047) {
            h.num_digits = 0;
            h.decimal_point = 0;
            h.truncated = false;
            return;
        }
        const mask: u64 = (@as(u64, 1) << @intCast(shift)) -% 1;
        while (rx < h.num_digits) {
            const new_digit: u8 = @as(u8, @truncate(n >> @intCast(shift)));
            const previous_2 = rx;
            rx +%= 1;
            n = (10 *% (n & mask)) +% @as(u64, h.digits[@intCast(previous_2)]);
            const previous_3 = wx;
            wx +%= 1;
            h.digits[@intCast(previous_3)] = new_digit;
        }
        while (n > 0) {
            const new_digit_1: u8 = @as(u8, @truncate(n >> @intCast(shift)));
            n = 10 *% (n & mask);
            if (wx < 800) {
                const previous_4 = wx;
                wx +%= 1;
                h.digits[@intCast(previous_4)] = new_digit_1;
            } else if (@as(i32, new_digit_1) > 0) {
                h.truncated = true;
            }
        }
        h.num_digits = wx;
        h.trim();
    }

    fn lshift(h: *HighPrecDec, arg_shift: i32) void {
        var shift: i32 = arg_shift;
        if (shift > 0) {
            while (shift > 60) {
                h.smallLshift(60);
                shift -= 60;
            }
            h.smallLshift(@as(u32, @bitCast(shift)));
        } else if (shift < 0) {
            while (shift < -60) {
                h.smallRshift(60);
                shift += 60;
            }
            h.smallRshift(@as(u32, @bitCast(-shift)));
        }
    }

    fn roundDown(h: *HighPrecDec, n: i32) void {
        if ((n < 0) or (h.num_digits <= @as(u32, @bitCast(n)))) {
            return;
        }
        h.num_digits = @as(u32, @bitCast(n));
        h.trim();
    }

    fn roundUp(h: *HighPrecDec, arg_n: i32) void {
        var n: i32 = arg_n;
        if ((n < 0) or (h.num_digits <= @as(u32, @bitCast(n)))) {
            return;
        }
        {
            n -= 1;
            while (n >= 0) : (n -= 1) {
                if (@as(i32, h.digits[@as(usize, @bitCast(@as(isize, @intCast(n))))]) < 9) {
                    h.digits[@as(usize, @bitCast(@as(isize, @intCast(n))))] +%= 1;
                    h.num_digits = @as(u32, @bitCast(n + 1));
                    return;
                }
            }
        }
        h.digits[0] = 1;
        h.num_digits = 1;
        h.decimal_point += 1;
    }

    fn roundNearest(h: *HighPrecDec, n: i32) void {
        if ((n < 0) or (h.num_digits <= @as(u32, @bitCast(n)))) {
            return;
        }
        var up: bool = @as(i32, h.digits[@as(usize, @bitCast(@as(isize, @intCast(n))))]) >= 5;
        if ((@as(i32, h.digits[@as(usize, @bitCast(@as(isize, @intCast(n))))]) == 5) and ((n + 1) == (@as(i32, @bitCast(h.num_digits))))) {
            up = h.truncated or ((n > 0) and ((@as(i32, h.digits[@as(usize, @bitCast(@as(isize, @intCast(n - 1))))]) & 1) != 0));
        }
        if (up) {
            h.roundUp(n);
        } else {
            h.roundDown(n);
        }
    }

    fn roundJustEnough(h: *HighPrecDec, exp2: i32, mantissa: u64) void {
        if ((mantissa == 0) or ((exp2 < 53) and (h.decimal_point >= (@as(i32, @bitCast(h.num_digits)))))) {
            return;
        }
        const min_incl_normal_exp2: i32 = -1022;
        const min_incl_normal_mantissa: u64 = 4503599627370496;
        var l_exp2: i32 = exp2;
        var l_mantissa: u64 = mantissa -% 1;
        if ((exp2 > min_incl_normal_exp2) and (mantissa <= min_incl_normal_mantissa)) {
            l_exp2 = exp2 - 1;
            l_mantissa = (2 *% mantissa) -% 1;
        }
        var lower: HighPrecDec = .{};
        lower.assign(((2 *% l_mantissa) +% 1), false);
        lower.lshift(l_exp2 - 53);
        var upper: HighPrecDec = .{};
        upper.assign(((2 *% mantissa) +% 1), false);
        upper.lshift(exp2 - 53);
        const inclusive: bool = (mantissa & 1) == 0;
        var upper_delta: i32 = -1;
        var ui: i32 = 0;
        while (true) : (ui += 1) {
            const hi: i32 = (ui - upper.decimal_point) + h.decimal_point;
            if (hi >= (@as(i32, @bitCast(h.num_digits)))) {
                break;
            }
            const hd: u8 = @as(u8, @bitCast(@as(i8, @truncate((if ((@as(u32, @bitCast(hi))) < h.num_digits) @as(i32, h.digits[@as(usize, @bitCast(@as(isize, @intCast(hi))))]) else 0)))));
            const li: i32 = (ui - upper.decimal_point) + lower.decimal_point;
            const ld: u8 = @as(u8, @bitCast(@as(i8, @truncate((if ((@as(u32, @bitCast(li))) < lower.num_digits) @as(i32, lower.digits[@as(usize, @bitCast(@as(isize, @intCast(li))))]) else 0)))));
            const can_round_down: bool = (@as(i32, ld) != @as(i32, hd)) or (inclusive and ((li + 1) == (@as(i32, @bitCast(lower.num_digits)))));
            const ud: u8 = @as(u8, @bitCast(@as(i8, @truncate((if ((@as(u32, @bitCast(ui))) < upper.num_digits) @as(i32, upper.digits[@as(usize, @bitCast(@as(isize, @intCast(ui))))]) else 0)))));
            if (upper_delta < 0) {
                if ((@as(i32, hd) + 1) < @as(i32, ud)) {
                    upper_delta = 1;
                } else if (@as(i32, hd) != @as(i32, ud)) {
                    upper_delta = 0;
                }
            } else if (upper_delta == 0) {
                if ((@as(i32, hd) != 9) or (@as(i32, ud) != 0)) {
                    upper_delta = 1;
                }
            }
            const can_round_up: bool = (upper_delta > 0) or ((upper_delta == 0) and (inclusive or ((ui + 1) < (@as(i32, @bitCast(upper.num_digits))))));
            if (can_round_down) {
                if (can_round_up) {
                    h.roundNearest(hi + 1);
                    return;
                } else {
                    h.roundDown(hi + 1);
                    return;
                }
            } else {
                if (can_round_up) {
                    h.roundUp(hi + 1);
                    return;
                }
            }
        }
    }

    fn toF64(h: *HighPrecDec, options: u32) ResultF64 {
        sw: switch (@as(u32, 900)) {
            900 => {
                const num_powers: u32 = 19;
                const powers: [19]u8 = .{ 0, 3, 6, 9, 13, 16, 19, 23, 26, 29, 33, 36, 39, 43, 46, 49, 53, 56, 59 };
                if ((h.num_digits == 0) or (h.decimal_point < -326)) {
                    continue :sw 1000;
                } else if (h.decimal_point > 310) {
                    continue :sw 1001;
                }
                var i_max: u32 = h.num_digits;
                if (i_max > 19) {
                    i_max = 19;
                }
                const exp10: i32 = h.decimal_point - (@as(i32, @bitCast(i_max)));
                if ((-307 <= exp10) and (exp10 <= 288)) {
                    var man: u64 = 0;
                    var i: u32 = 0;
                    {
                        i = 0;
                        while (i < i_max) : (i +%= 1) {
                            man = (10 *% man) +% @as(u64, h.digits[@intCast(i)]);
                        }
                    }
                    while (man != 0) {
                        const r0: i64 = privParseNumberF64EiselLemire((man +% 0), exp10);
                        if (r0 < 0) {
                            break;
                        } else if (h.num_digits > 19) {
                            const r1: i64 = privParseNumberF64EiselLemire((man +% 1), exp10);
                            if (r1 != r0) {
                                break;
                            }
                        }
                        var ret: ResultF64 = .{};
                        ret.status.repr = null;
                        ret.value = ieee754.fromU64ToF64((@as(u64, @bitCast(r0))) | ((@as(u64, @intFromBool(h.negative))) << 63));
                        return ret;
                    }
                }
                const f64_bias: i32 = -1023;
                var exp2: i32 = 0;
                while (h.decimal_point > 1) {
                    const n: u32 = @as(u32, @bitCast(h.decimal_point));
                    const shift: u32 = @as(u32, @bitCast((if (n < num_powers) @as(i32, powers[@intCast(n)]) else 60)));
                    h.smallRshift(shift);
                    if (h.decimal_point < -2047) {
                        continue :sw 1000;
                    }
                    exp2 += @as(i32, @bitCast(shift));
                }
                while (h.decimal_point < 0) {
                    var shift_1: u32 = 0;
                    const n_1: u32 = @as(u32, @bitCast(-h.decimal_point));
                    shift_1 = (if (n_1 < num_powers) (@as(u32, powers[@intCast(n_1)]) +% 1) else 60);
                    h.smallLshift(shift_1);
                    if (h.decimal_point > 2047) {
                        continue :sw 1001;
                    }
                    exp2 -= @as(i32, @bitCast(shift_1));
                }
                const man3: i32 = ((100 * @as(i32, h.digits[0])) + (if (h.num_digits > 1) (10 * @as(i32, h.digits[1])) else 0)) + (if (h.num_digits > 2) @as(i32, h.digits[2]) else 0);
                var additional_lshift: i32 = 0;
                if (h.decimal_point == 0) {
                    if (man3 < 125) {
                        additional_lshift = 4;
                    } else if (man3 < 250) {
                        additional_lshift = 3;
                    } else if (man3 < 500) {
                        additional_lshift = 2;
                    } else {
                        additional_lshift = 1;
                    }
                } else {
                    if (man3 < 200) {
                        additional_lshift = 0;
                    } else if (man3 < 400) {
                        additional_lshift = -1;
                    } else if (man3 < 800) {
                        additional_lshift = -2;
                    } else {
                        additional_lshift = -3;
                    }
                }
                exp2 -= additional_lshift;
                const final_lshift: u32 = @as(u32, @bitCast(52 + additional_lshift));
                while ((f64_bias + 1) > exp2) {
                    var n_2: u32 = @as(u32, @bitCast((f64_bias + 1) - exp2));
                    if (n_2 > 60) {
                        n_2 = 60;
                    }
                    h.smallRshift(n_2);
                    exp2 += @as(i32, @bitCast(n_2));
                }
                if ((exp2 - f64_bias) >= 2047) {
                    continue :sw 1001;
                }
                h.smallLshift(final_lshift);
                var man2: u64 = h.roundedInteger();
                if ((man2 >> 53) != 0) {
                    man2 >>= 1;
                    exp2 += 1;
                    if ((exp2 - f64_bias) >= 2047) {
                        continue :sw 1001;
                    }
                }
                if ((man2 >> 52) == 0) {
                    exp2 = f64_bias;
                }
                const exp2_bits: u64 = @as(u64, @bitCast(@as(i64, (exp2 - f64_bias) & 2047)));
                const bits: u64 = ((man2 & 4503599627370495) | (exp2_bits << 52)) | (if (h.negative) @as(u64, 9223372036854775808) else 0);
                var ret_1: ResultF64 = .{};
                ret_1.status.repr = null;
                ret_1.value = ieee754.fromU64ToF64(bits);
                return ret_1;
            },
            1000 => {
                const bits_1: u64 = (if (h.negative) @as(u64, 9223372036854775808) else 0);
                var ret_2: ResultF64 = .{};
                ret_2.status.repr = null;
                ret_2.value = ieee754.fromU64ToF64(bits_1);
                return ret_2;
            },
            1001 => {
                if ((options & 32) != 0) {
                    var ret_3: ResultF64 = .{};
                    ret_3.status.repr = Status.error_bad_argument.repr;
                    ret_3.value = @as(f64, @floatFromInt(0));
                    return ret_3;
                }
                const bits_2: u64 = (if (h.negative) @as(u64, 18442240474082181120) else 9218868437227405312);
                var ret_4: ResultF64 = .{};
                ret_4.status.repr = null;
                ret_4.value = ieee754.fromU64ToF64(bits_2);
                return ret_4;
            },
            else => unreachable,
        }
    }

    fn renderExponentAbsent(dst: []u8, h: *HighPrecDec, precision: u32, options: u32) usize {
        var n: usize = @as(usize, @bitCast(@as(isize, @intCast((if (h.negative or ((options & 512) != 0)) @as(i32, 1) else 0)))));
        if (h.decimal_point <= 0) {
            n +%= 1;
        } else {
            n +%= @as(usize, @bitCast(@as(isize, @intCast(h.decimal_point))));
        }
        if (precision > 0) {
            n +%= @as(usize, @intCast(precision +% 1));
        }
        if (n > dst.len) {
            return 0;
        }
        var ptr: [*]u8 = (if ((options & 256) != 0) (dst.ptr + (dst.len -% n)) else dst.ptr);
        if (h.negative) {
            const previous_1 = ptr;
            ptr += 1;
            previous_1[0] = '-';
        } else if ((options & 512) != 0) {
            const previous_2 = ptr;
            ptr += 1;
            previous_2[0] = '+';
        }
        if (h.decimal_point <= 0) {
            const previous_3 = ptr;
            ptr += 1;
            previous_3[0] = '0';
        } else {
            const m: u32 = @as(u32, @min(h.num_digits, @as(u32, @bitCast(h.decimal_point))));
            var i: u32 = 0;
            while (i < m) : (i +%= 1) {
                const previous_4 = ptr;
                ptr += 1;
                previous_4[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | @as(i32, h.digits[@intCast(i)]))))));
            }
            while (i < @as(u32, @bitCast(h.decimal_point))) : (i +%= 1) {
                const previous_5 = ptr;
                ptr += 1;
                previous_5[0] = '0';
            }
        }
        if (precision > 0) {
            const previous_6 = ptr;
            ptr += 1;
            previous_6[0] = @as(u8, @bitCast(@as(i8, @truncate((if (((options & 4096) != 0)) @as(i32, ',') else '.')))));
            var i_1: u32 = 0;
            while (i_1 < precision) : (i_1 +%= 1) {
                const j: u32 = (@as(u32, @bitCast(h.decimal_point))) +% i_1;
                const previous_7 = ptr;
                ptr += 1;
                previous_7[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | (if ((j < h.num_digits)) @as(i32, h.digits[@intCast(j)]) else 0))))));
            }
        }
        return n;
    }

    fn renderExponentPresent(dst: []u8, h: *HighPrecDec, precision: u32, options: u32) usize {
        var exp: i32 = 0;
        if (h.num_digits > 0) {
            exp = h.decimal_point - 1;
        }
        const negative_exp: bool = exp < 0;
        if (negative_exp) {
            exp = -exp;
        }
        var n: usize = @as(usize, @bitCast(@as(isize, @intCast((if (h.negative or ((options & 512) != 0)) @as(i32, 4) else 3)))));
        if (precision > 0) {
            n +%= @as(usize, @intCast(precision +% 1));
        }
        n +%= @as(usize, @bitCast(@as(isize, @intCast((if (exp < 100) @as(i32, 2) else 3)))));
        if (n > dst.len) {
            return 0;
        }
        var ptr: [*]u8 = (if ((options & 256) != 0) (dst.ptr + (dst.len -% n)) else dst.ptr);
        if (h.negative) {
            const previous_1 = ptr;
            ptr += 1;
            previous_1[0] = '-';
        } else if ((options & 512) != 0) {
            const previous_2 = ptr;
            ptr += 1;
            previous_2[0] = '+';
        }
        if (h.num_digits > 0) {
            const previous_3 = ptr;
            ptr += 1;
            previous_3[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | @as(i32, h.digits[0]))))));
        } else {
            const previous_4 = ptr;
            ptr += 1;
            previous_4[0] = '0';
        }
        if (precision > 0) {
            const previous_5 = ptr;
            ptr += 1;
            previous_5[0] = @as(u8, @bitCast(@as(i8, @truncate((if (((options & 4096) != 0)) @as(i32, ',') else '.')))));
            var i: u32 = 1;
            const j: u32 = @as(u32, @min(h.num_digits, precision +% 1));
            while (i < j) : (i +%= 1) {
                const previous_6 = ptr;
                ptr += 1;
                previous_6[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | @as(i32, h.digits[@intCast(i)]))))));
            }
            while (i <= precision) : (i +%= 1) {
                const previous_7 = ptr;
                ptr += 1;
                previous_7[0] = '0';
            }
        }
        const previous_8 = ptr;
        ptr += 1;
        previous_8[0] = 'e';
        const previous_9 = ptr;
        ptr += 1;
        previous_9[0] = @as(u8, @bitCast(@as(i8, @truncate((if (negative_exp) @as(i32, '-') else '+')))));
        if (exp < 10) {
            const previous_10 = ptr;
            ptr += 1;
            previous_10[0] = '0';
            const previous_11 = ptr;
            ptr += 1;
            previous_11[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | exp)))));
        } else if (exp < 100) {
            const previous_12 = ptr;
            ptr += 1;
            previous_12[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | (@divTrunc(exp, 10)))))));
            const previous_13 = ptr;
            ptr += 1;
            previous_13[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | (@rem(exp, 10)))))));
        } else {
            const e: i32 = @divTrunc(exp, 100);
            exp -= e * 100;
            const previous_14 = ptr;
            ptr += 1;
            previous_14[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | e)))));
            const previous_15 = ptr;
            ptr += 1;
            previous_15[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | (@divTrunc(exp, 10)))))));
            const previous_16 = ptr;
            ptr += 1;
            previous_16[0] = @as(u8, @bitCast(@as(i8, @truncate(('0' | (@rem(exp, 10)))))));
        }
        return n;
    }
};

pub const strconv = struct {
    pub const PARSE_NUMBER_XXX__DEFAULT_OPTIONS = 0x00000000;
    pub const PARSE_NUMBER_XXX__ALLOW_MULTIPLE_LEADING_ZEROES = 0x00000001;
    pub const PARSE_NUMBER_XXX__ALLOW_UNDERSCORES = 0x00000002;
    pub const PARSE_NUMBER_FXX__DECIMAL_SEPARATOR_IS_A_COMMA = 0x00000010;
    pub const PARSE_NUMBER_FXX__REJECT_INF_AND_NAN = 0x00000020;
    pub const PARSE_NUMBER_IXX__ALLOW_0D_PREFIX = 0x00000200;
    pub const PARSE_NUMBER_IXX__ALLOW_0X_PREFIX = 0x00000800;
    pub const RENDER_NUMBER_XXX__DEFAULT_OPTIONS = 0x00000000;
    pub const RENDER_NUMBER_XXX__ALIGN_RIGHT = 0x00000100;
    pub const RENDER_NUMBER_XXX__LEADING_PLUS_SIGN = 0x00000200;
    pub const RENDER_NUMBER_FXX__DECIMAL_SEPARATOR_IS_A_COMMA = 0x00001000;
    pub const RENDER_NUMBER_FXX__EXPONENT_ABSENT = 0x00002000;
    pub const RENDER_NUMBER_FXX__EXPONENT_PRESENT = 0x00004000;
    pub const RENDER_NUMBER_FXX__JUST_ENOUGH_PRECISION = 0x00008000;

    pub fn parseNumberF64(s: []const u8, options: u32) ResultF64 {
        sw: switch (@as(u32, 900)) {
            900 => {
                if (s.len >= 256) {
                    if (s.len > 1048575) {
                        var ret: ResultF64 = .{};
                        ret.status.repr = Status.error_bad_argument_length_too_long.repr;
                        ret.value = @as(f64, @floatFromInt(0));
                        return ret;
                    }
                    continue :sw 1000;
                }
                var z: [256]u8 = @splat(0);
                @memcpy(z[0..].ptr[0..s.len], s.ptr[0..s.len]);
                z[s.len] = 0;
                var p: [*]const u8 = z[0..].ptr;
                const negative: bool = (@as(i32, p[0]) == '-');
                if (negative) {
                    p += 1;
                }
                const start_of_digits_ptr: [*]const u8 = p;
                var man: u64 = 0;
                if ((@as(i32, p[0]) == '0')) {
                    man = 0;
                    p += 1;
                    if (privIsDecimalDigit(p[0])) {
                        continue :sw 1000;
                    }
                } else if (privIsDecimalDigit(p[0])) {
                    man = @as(u64, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))))));
                    p += 1;
                    while (privIsDecimalDigit(p[0])) : (p += 1) {
                        man = ((10 *% man) +% @as(u64, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                    }
                } else {
                    continue :sw 1000;
                }
                var exp10: i32 = 0;
                if ((@as(i32, p[0]) == (if (((options & 16) != 0)) @as(i32, ',') else '.'))) {
                    p += 1;
                    const first_after_separator_ptr: [*]const u8 = p;
                    if (!privIsDecimalDigit(p[0])) {
                        continue :sw 1000;
                    }
                    man = ((10 *% man) +% @as(u64, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                    p += 1;
                    while (privIsDecimalDigit(p[0])) : (p += 1) {
                        man = ((10 *% man) +% @as(u64, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                    }
                    exp10 = @as(i32, @truncate(ptrDiffU8(first_after_separator_ptr, p)));
                }
                var digit_count: u32 = @as(u32, @bitCast(@as(i32, @truncate(ptrDiffU8(p, start_of_digits_ptr)))));
                if (((@as(i32, p[0]) | 32) == 'e')) {
                    p += 1;
                    var exp_sign: i32 = 1;
                    if ((@as(i32, p[0]) == '-')) {
                        p += 1;
                        exp_sign = -1;
                    } else if ((@as(i32, p[0]) == '+')) {
                        p += 1;
                    }
                    if (!privIsDecimalDigit(p[0])) {
                        continue :sw 1000;
                    }
                    var exp_num: i32 = @as(i32, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0')))))));
                    p += 1;
                    if (privIsDecimalDigit(p[0])) {
                        exp_num = ((10 * exp_num) + @as(i32, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                        p += 1;
                    }
                    if (privIsDecimalDigit(p[0])) {
                        exp_num = ((10 * exp_num) + @as(i32, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                        p += 1;
                    }
                    while (privIsDecimalDigit(p[0])) {
                        if (exp_num > 16777216) {
                            continue :sw 1000;
                        }
                        exp_num = ((10 * exp_num) + @as(i32, (@as(u8, @bitCast(@as(i8, @truncate((@as(i32, p[0]) - '0'))))))));
                        p += 1;
                    }
                    exp10 += exp_sign * exp_num;
                }
                if (p != @as([*]const u8, @ptrCast(@alignCast(z[s.len..].ptr)))) {
                    continue :sw 1000;
                }
                if (digit_count > 19) {
                    var q: [*]const u8 = start_of_digits_ptr;
                    while (((@as(i32, q[0]) == '0') or (@as(i32, q[0]) == '.'))) : (q += 1) {}
                    digit_count -%= @as(u32, @bitCast(@as(i32, @truncate(ptrDiffU8(q, start_of_digits_ptr)))));
                    if (digit_count > 19) {
                        continue :sw 1000;
                    }
                }
                if ((exp10 < -307) or (288 < exp10)) {
                    continue :sw 1000;
                }
                if (((-22 <= exp10) and (exp10 <= 22)) and ((man >> 53) == 0)) {
                    var d: f64 = @as(f64, @floatFromInt(man));
                    if (exp10 >= 0) {
                        d *= f64_powers_of_10[@as(usize, @bitCast(@as(isize, @intCast(exp10))))];
                    } else {
                        d /= f64_powers_of_10[@as(usize, @bitCast(@as(isize, @intCast(-exp10))))];
                    }
                    var ret_1: ResultF64 = .{};
                    ret_1.status.repr = null;
                    ret_1.value = (if (negative) -d else d);
                    return ret_1;
                }
                if (man == 0) {
                    continue :sw 1000;
                }
                const r: i64 = privParseNumberF64EiselLemire(man, exp10);
                if (r < 0) {
                    continue :sw 1000;
                }
                var ret_2: ResultF64 = .{};
                ret_2.status.repr = null;
                ret_2.value = ieee754.fromU64ToF64((@as(u64, @bitCast(r))) | ((@as(u64, @intFromBool(negative))) << 63));
                return ret_2;
            },
            1000 => {
                var h: HighPrecDec = .{};
                const status: Status = h.parse(s, options);
                if (!status.isOk()) {
                    return privParseNumberF64Special(s, options);
                }
                return h.toF64(options);
            },
            else => unreachable,
        }
    }

    pub fn renderNumberF64(dst: []u8, x: f64, arg_precision: u32, options: u32) usize {
        var precision: u32 = arg_precision;
        const bits: u64 = ieee754.fromF64ToU64(x);
        const neg: bool = (bits >> 63) != 0;
        var exp2: i32 = (@as(i32, @bitCast(@as(u32, @truncate(bits >> 52))))) & 2047;
        var man: u64 = bits & 4503599627370495;
        if (exp2 == 2047) {
            if (man != 0) {
                return privRenderNan(dst);
            }
            return privRenderInf(dst, neg, options);
        } else if (exp2 == 0) {
            exp2 = -1022;
        } else {
            exp2 -= 1023;
            man |= 4503599627370496;
        }
        if (precision > 4095) {
            precision = 4095;
        }
        var h: HighPrecDec = .{};
        h.assign(man, neg);
        if (h.num_digits > 0) {
            h.lshift(exp2 - 52);
        }
        switch (options & (8192 | 16384)) {
            8192 => {
                if ((options & 32768) != 0) {
                    h.roundJustEnough(exp2, man);
                    const p: i32 = (@as(i32, @bitCast(h.num_digits))) - h.decimal_point;
                    precision = @as(u32, @bitCast(@as(i32, @max(0, p))));
                } else {
                    h.roundNearest((@as(i32, @bitCast(precision))) + h.decimal_point);
                }
                return HighPrecDec.renderExponentAbsent(dst, &h, precision, options);
            },
            16384 => {
                if ((options & 32768) != 0) {
                    h.roundJustEnough(exp2, man);
                    precision = (if (h.num_digits > 0) (h.num_digits -% 1) else 0);
                } else {
                    h.roundNearest((@as(i32, @bitCast(precision))) + 1);
                }
                return HighPrecDec.renderExponentPresent(dst, &h, precision, options);
            },
            else => {},
        }
        var e_threshold: i32 = 0;
        if ((options & 32768) != 0) {
            h.roundJustEnough(exp2, man);
            precision = h.num_digits;
            e_threshold = 6;
        } else {
            if (precision == 0) {
                precision = 1;
            }
            h.roundNearest(@as(i32, @bitCast(precision)));
            e_threshold = @as(i32, @bitCast(precision));
            const nd: i32 = @as(i32, @bitCast(h.num_digits));
            if ((e_threshold > nd) and (nd >= h.decimal_point)) {
                e_threshold = nd;
            }
        }
        const e: i32 = h.decimal_point - 1;
        if ((e < -4) or (e_threshold <= e)) {
            const p_1: u32 = @as(u32, @min(precision, h.num_digits));
            return HighPrecDec.renderExponentPresent(dst, &h, (if (p_1 > 0) (p_1 -% 1) else 0), options);
        }
        var p_2: i32 = @as(i32, @bitCast(precision));
        if (p_2 > h.decimal_point) {
            p_2 = @as(i32, @bitCast(h.num_digits));
        }
        precision = @as(u32, @bitCast(@as(i32, @max(0, p_2 - h.decimal_point))));
        return HighPrecDec.renderExponentAbsent(dst, &h, precision, options);
    }

    pub fn parseNumberI64(s: []const u8, options: u32) ResultI64 {
        var p: [*]const u8 = emptyConstPtr(u8);
        var q: [*]const u8 = emptyConstPtr(u8);
        var negative: bool = false;
        sw: switch (@as(u32, 900)) {
            900 => {
                p = s.ptr;
                q = s.ptr + s.len;
                if ((options & 2) != 0) {
                    while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                }
                negative = false;
                if (@intFromPtr(p) >= @intFromPtr(q)) {
                    continue :sw 1000;
                } else if ((@as(i32, p[0]) == '-')) {
                    p += 1;
                    negative = true;
                } else if ((@as(i32, p[0]) == '+')) {
                    p += 1;
                }
                const r: ResultU64 = strconv.parseNumberU64(p[0..byteDistance(q, p)], options);
                if (r.status.repr != null) {
                    var ret: ResultI64 = .{};
                    ret.status.repr = r.status.repr;
                    ret.value = 0;
                    return ret;
                } else if (negative) {
                    if (r.value < 9223372036854775808) {
                        var ret_1: ResultI64 = .{};
                        ret_1.status.repr = null;
                        ret_1.value = -(@as(i64, @bitCast(r.value)));
                        return ret_1;
                    } else if (r.value == 9223372036854775808) {
                        var ret_2: ResultI64 = .{};
                        ret_2.status.repr = null;
                        ret_2.value = -9223372036854775807 - 1;
                        return ret_2;
                    }
                    continue :sw 1001;
                } else if (r.value > 9223372036854775807) {
                    continue :sw 1001;
                } else {
                    var ret_3: ResultI64 = .{};
                    ret_3.status.repr = null;
                    ret_3.value = @as(i64, @bitCast(r.value));
                    return ret_3;
                }
                continue :sw 1000;
            },
            1000 => {
                var ret_4: ResultI64 = .{};
                ret_4.status.repr = Status.error_bad_argument.repr;
                ret_4.value = 0;
                return ret_4;
            },
            1001 => {
                var ret_5: ResultI64 = .{};
                ret_5.status.repr = Status.error_out_of_bounds.repr;
                ret_5.value = 0;
                return ret_5;
            },
            else => unreachable,
        }
    }

    pub fn parseNumberU64(s: []const u8, options: u32) ResultU64 {
        var p: [*]const u8 = emptyConstPtr(u8);
        var q: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                if (s.len > 1048575) {
                    var ret: ResultU64 = .{};
                    ret.status.repr = Status.error_bad_argument_length_too_long.repr;
                    ret.value = 0;
                    return ret;
                }
                p = s.ptr;
                q = s.ptr + s.len;
                if ((options & 2) != 0) {
                    while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                }
                if (@intFromPtr(p) >= @intFromPtr(q)) {
                    continue :sw 1000;
                } else if ((@as(i32, p[0]) == '0')) {
                    p += 1;
                    if (@intFromPtr(p) >= @intFromPtr(q)) {
                        continue :sw 1001;
                    }
                    if ((options & 2) != 0) {
                        if ((@as(i32, p[0]) == '_')) {
                            p += 1;
                            while (@intFromPtr(p) < @intFromPtr(q)) : (p += 1) {
                                if ((@as(i32, p[0]) != '_')) {
                                    if ((options & 1) != 0) {
                                        continue :sw 1002;
                                    }
                                    continue :sw 1000;
                                }
                            }
                            continue :sw 1001;
                        }
                    }
                    if (((@as(i32, p[0]) == 'x') or (@as(i32, p[0]) == 'X'))) {
                        p += 1;
                        if ((options & 2) != 0) {
                            while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                        }
                        if ((@intFromPtr(p) < @intFromPtr(q)) and ((options & 2048) != 0)) {
                            continue :sw 1003;
                        }
                        continue :sw 1000;
                    } else if (((@as(i32, p[0]) == 'd') or (@as(i32, p[0]) == 'D'))) {
                        p += 1;
                        if ((options & 2) != 0) {
                            while (((@intFromPtr(p) < @intFromPtr(q)) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
                        }
                        if ((@intFromPtr(p) < @intFromPtr(q)) and ((options & 512) != 0)) {
                            continue :sw 1002;
                        }
                        continue :sw 1000;
                    }
                    if ((options & 1) != 0) {
                        continue :sw 1002;
                    }
                    continue :sw 1000;
                }
                continue :sw 1002;
            },
            1000 => {
                var ret_4: ResultU64 = .{};
                ret_4.status.repr = Status.error_bad_argument.repr;
                ret_4.value = 0;
                return ret_4;
            },
            1001 => {
                var ret_3: ResultU64 = .{};
                ret_3.status.repr = null;
                ret_3.value = 0;
                return ret_3;
            },
            1002 => {
                const previous_2 = p;
                p += 1;
                var v: u64 = @as(u64, parse_number_decimal_digits[@as(usize, @intCast(previous_2[0]))]);
                if (v == 0) {
                    continue :sw 1000;
                }
                v &= 15;
                const max10: u64 = 1844674407370955161;
                const max1: u8 = 5;
                while (@intFromPtr(p) < @intFromPtr(q)) : (p += 1) {
                    if (((@as(i32, p[0]) == '_') and ((options & 2) != 0))) {
                        continue;
                    }
                    var digit: u8 = parse_number_decimal_digits[@as(usize, @intCast(p[0]))];
                    if (@as(i32, digit) == 0) {
                        continue :sw 1000;
                    }
                    digit &= 15;
                    if ((v > max10) or ((v == max10) and (@as(i32, digit) > @as(i32, max1)))) {
                        continue :sw 1004;
                    }
                    v = (10 *% v) +% (@as(u64, digit));
                }
                var ret_1: ResultU64 = .{};
                ret_1.status.repr = null;
                ret_1.value = v;
                return ret_1;
            },
            1003 => {
                const previous_4 = p;
                p += 1;
                var v_1: u64 = @as(u64, parse_number_hexadecimal_digits[@as(usize, @intCast(previous_4[0]))]);
                if (v_1 == 0) {
                    continue :sw 1000;
                }
                v_1 &= 15;
                while (@intFromPtr(p) < @intFromPtr(q)) : (p += 1) {
                    if (((@as(i32, p[0]) == '_') and ((options & 2) != 0))) {
                        continue;
                    }
                    var digit_1: u8 = parse_number_hexadecimal_digits[@as(usize, @intCast(p[0]))];
                    if (@as(i32, digit_1) == 0) {
                        continue :sw 1000;
                    }
                    digit_1 &= 15;
                    if ((v_1 >> 60) != 0) {
                        continue :sw 1004;
                    }
                    v_1 = (v_1 << 4) | (@as(u64, digit_1));
                }
                var ret_2: ResultU64 = .{};
                ret_2.status.repr = null;
                ret_2.value = v_1;
                return ret_2;
            },
            1004 => {
                var ret_5: ResultU64 = .{};
                ret_5.status.repr = Status.error_out_of_bounds.repr;
                ret_5.value = 0;
                return ret_5;
            },
            else => unreachable,
        }
    }

    pub fn renderNumberI64(dst: []u8, x: i64, options: u32) usize {
        return privRenderNumberU64(dst, @abs(x), options, x < 0);
    }

    pub fn renderNumberU64(dst: []u8, x: u64, options: u32) usize {
        return privRenderNumberU64(dst, x, options, false);
    }
};

pub const base16 = struct {
    pub const DEFAULT_OPTIONS = 0x00000000;

    pub fn decode2(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        _ = options;
        var o: TransformOutput = .{};
        const src_len2: usize = src.len / 2;
        var len: usize = 0;
        if (dst.len < src_len2) {
            len = dst.len;
            o.status.repr = Status.suspension_short_write.repr;
        } else {
            len = src_len2;
            if (!src_closed) {
                o.status.repr = Status.suspension_short_read.repr;
            } else if ((src.len & 1) != 0) {
                o.status.repr = Status.error_bad_data.repr;
            } else {
                o.status.repr = null;
            }
        }
        var d: [*]u8 = dst.ptr;
        var s: [*]const u8 = src.ptr;
        var n: usize = len;
        while (true) {
            const previous_1 = n;
            n -%= 1;
            if (!(previous_1 != 0)) break;
            d[0] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, parse_number_hexadecimal_digits[@as(usize, @intCast(s[0]))]) << 4) | (@as(i32, parse_number_hexadecimal_digits[@as(usize, @intCast(s[1]))]) & 15)))));
            d += 1;
            s += 2;
        }
        o.num_dst = len;
        o.num_src = len *% 2;
        return o;
    }

    pub fn decode4(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        _ = options;
        var o: TransformOutput = .{};
        const src_len4: usize = src.len / 4;
        var len: usize = (if (dst.len < src_len4) dst.len else src_len4);
        if (dst.len < src_len4) {
            len = dst.len;
            o.status.repr = Status.suspension_short_write.repr;
        } else {
            len = src_len4;
            if (!src_closed) {
                o.status.repr = Status.suspension_short_read.repr;
            } else if ((src.len & 3) != 0) {
                o.status.repr = Status.error_bad_data.repr;
            } else {
                o.status.repr = null;
            }
        }
        var d: [*]u8 = dst.ptr;
        var s: [*]const u8 = src.ptr;
        var n: usize = len;
        while (true) {
            const previous_1 = n;
            n -%= 1;
            if (!(previous_1 != 0)) break;
            d[0] = @as(u8, @bitCast(@as(i8, @truncate((@as(i32, parse_number_hexadecimal_digits[@as(usize, @intCast(s[2]))]) << 4) | (@as(i32, parse_number_hexadecimal_digits[@as(usize, @intCast(s[3]))]) & 15)))));
            d += 1;
            s += 4;
        }
        o.num_dst = len;
        o.num_src = len *% 4;
        return o;
    }

    pub fn encode2(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        _ = options;
        var o: TransformOutput = .{};
        const dst_len2: usize = dst.len / 2;
        var len: usize = 0;
        if (dst_len2 < src.len) {
            len = dst_len2;
            o.status.repr = Status.suspension_short_write.repr;
        } else {
            len = src.len;
            if (!src_closed) {
                o.status.repr = Status.suspension_short_read.repr;
            } else {
                o.status.repr = null;
            }
        }
        var d: [*]u8 = dst.ptr;
        var s: [*]const u8 = src.ptr;
        var n: usize = len;
        while (true) {
            const previous_1 = n;
            n -%= 1;
            if (!(previous_1 != 0)) break;
            const c: u8 = s[0];
            d[0] = encode_base16[@as(usize, @bitCast(@as(isize, @intCast(@as(i32, c) >> 4))))];
            d[1] = encode_base16[@as(usize, @bitCast(@as(isize, @intCast(@as(i32, c) & 15))))];
            d += 2;
            s += 1;
        }
        o.num_dst = len *% 2;
        o.num_src = len;
        return o;
    }

    pub fn encode4(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        _ = options;
        var o: TransformOutput = .{};
        const dst_len4: usize = dst.len / 4;
        var len: usize = 0;
        if (dst_len4 < src.len) {
            len = dst_len4;
            o.status.repr = Status.suspension_short_write.repr;
        } else {
            len = src.len;
            if (!src_closed) {
                o.status.repr = Status.suspension_short_read.repr;
            } else {
                o.status.repr = null;
            }
        }
        var d: [*]u8 = dst.ptr;
        var s: [*]const u8 = src.ptr;
        var n: usize = len;
        while (true) {
            const previous_1 = n;
            n -%= 1;
            if (!(previous_1 != 0)) break;
            const c: u8 = s[0];
            d[0] = 92;
            d[1] = 'x';
            d[2] = encode_base16[@as(usize, @bitCast(@as(isize, @intCast(@as(i32, c) >> 4))))];
            d[3] = encode_base16[@as(usize, @bitCast(@as(isize, @intCast(@as(i32, c) & 15))))];
            d += 4;
            s += 1;
        }
        o.num_dst = len *% 4;
        o.num_src = len;
        return o;
    }
};

pub const base64 = struct {
    pub const DEFAULT_OPTIONS = 0x00000000;
    pub const DECODE_ALLOW_PADDING = 0x00000001;
    pub const ENCODE_EMIT_PADDING = 0x00000002;
    pub const URL_ALPHABET = 0x00000100;

    pub fn decode(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        var alphabet: [*]const u8 = emptyConstPtr(u8);
        var o: TransformOutput = .{};
        var d_ptr: [*]u8 = emptyMutPtr(u8);
        var d_len: usize = 0;
        var s_ptr: [*]const u8 = emptyConstPtr(u8);
        var s_len: usize = 0;
        var pad: bool = false;
        sw: switch (@as(u32, 900)) {
            900 => {
                alphabet = (if ((options & 256) != 0) @as([*]const u8, &base64_decode_url) else @as([*]const u8, &base64_decode_std));
                d_ptr = dst.ptr;
                d_len = dst.len;
                s_ptr = src.ptr;
                s_len = src.len;
                pad = false;
                while (s_len >= 4) {
                    var s: u32 = peekU32LE(s_ptr);
                    const s0: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s >> 0)))]);
                    const s1: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s >> 8)))]);
                    const s2: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s >> 16)))]);
                    const s3: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s >> 24)))]);
                    if (((((s0 | s1) | s2) | s3) & 192) != 0) {
                        if (s_len > 4) {
                            o.status.repr = Status.error_bad_data.repr;
                            continue :sw 1000;
                        } else if (!src_closed) {
                            o.status.repr = Status.suspension_short_read.repr;
                            continue :sw 1000;
                        } else if ((((options & 1) != 0) and (@as(i32, s_ptr[3]) == '='))) {
                            pad = true;
                            if ((@as(i32, s_ptr[2]) == '=')) {
                                continue :sw 1001;
                            }
                            continue :sw 1002;
                        }
                        o.status.repr = Status.error_bad_data.repr;
                        continue :sw 1000;
                    }
                    if (d_len < 3) {
                        o.status.repr = Status.suspension_short_write.repr;
                        continue :sw 1000;
                    }
                    s_ptr += 4;
                    s_len -%= 4;
                    s = (((s0 << 18) | (s1 << 12)) | (s2 << 6)) | (s3 << 0);
                    d_ptr[0] = @as(u8, @truncate(s >> 16));
                    d_ptr += 1;
                    d_ptr[0] = @as(u8, @truncate(s >> 8));
                    d_ptr += 1;
                    d_ptr[0] = @as(u8, @truncate(s >> 0));
                    d_ptr += 1;
                    d_len -%= 3;
                }
                if (!src_closed) {
                    o.status.repr = Status.suspension_short_read.repr;
                    continue :sw 1000;
                }
                if (s_len == 0) {
                    o.status.repr = null;
                    continue :sw 1000;
                } else if (s_len == 1) {
                    o.status.repr = Status.error_bad_data.repr;
                    continue :sw 1000;
                } else if (s_len == 2) {
                    continue :sw 1001;
                }
                continue :sw 1002;
            },
            1000 => {
                o.num_dst = byteDistance(d_ptr, dst.ptr);
                o.num_src = byteDistance(s_ptr, src.ptr);
                return o;
            },
            1001 => {
                var s_2: u32 = @as(u32, peekU16LE(s_ptr));
                const s0_2: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s_2 >> 0)))]);
                const s1_2: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s_2 >> 8)))]);
                if (((s0_2 & 192) != 0) or ((s1_2 & 207) != 0)) {
                    o.status.repr = Status.error_bad_data.repr;
                    continue :sw 1000;
                }
                if (d_len < 1) {
                    o.status.repr = Status.suspension_short_write.repr;
                    continue :sw 1000;
                }
                s_ptr = ptrAddSigned(s_ptr, (if (pad) @as(i32, 4) else 2));
                s_2 = (s0_2 << 18) | (s1_2 << 12);
                d_ptr[0] = @as(u8, @truncate(s_2 >> 16));
                d_ptr += 1;
                o.status.repr = null;
                continue :sw 1000;
            },
            1002 => {
                var s_1: u32 = peekU24LE(s_ptr);
                const s0_1: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s_1 >> 0)))]);
                const s1_1: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s_1 >> 8)))]);
                const s2_1: u32 = @as(u32, alphabet[@as(usize, @intCast(255 & (s_1 >> 16)))]);
                if ((((s0_1 & 192) != 0) or ((s1_1 & 192) != 0)) or ((s2_1 & 195) != 0)) {
                    o.status.repr = Status.error_bad_data.repr;
                    continue :sw 1000;
                }
                if (d_len < 2) {
                    o.status.repr = Status.suspension_short_write.repr;
                    continue :sw 1000;
                }
                s_ptr = ptrAddSigned(s_ptr, (if (pad) @as(i32, 4) else 3));
                s_1 = ((s0_1 << 18) | (s1_1 << 12)) | (s2_1 << 6);
                d_ptr[0] = @as(u8, @truncate(s_1 >> 16));
                d_ptr += 1;
                d_ptr[0] = @as(u8, @truncate(s_1 >> 8));
                d_ptr += 1;
                o.status.repr = null;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    pub fn encode(dst: []u8, src: []const u8, src_closed: bool, options: u32) TransformOutput {
        var alphabet: [*]const u8 = emptyConstPtr(u8);
        var o: TransformOutput = .{};
        var d_ptr: [*]u8 = emptyMutPtr(u8);
        var d_len: usize = 0;
        var s_ptr: [*]const u8 = emptyConstPtr(u8);
        var s_len: usize = 0;
        sw: switch (@as(u32, 900)) {
            900 => {
                alphabet = (if ((options & 256) != 0) @as([*]const u8, &base64_encode_url) else @as([*]const u8, &base64_encode_std));
                d_ptr = dst.ptr;
                d_len = dst.len;
                s_ptr = src.ptr;
                s_len = src.len;
                while (s_len >= 3) {
                    if (d_len < 4) {
                        o.status.repr = Status.suspension_short_write.repr;
                        continue :sw 1000;
                    }
                    const s: u32 = peekU24BE(s_ptr);
                    s_ptr += 3;
                    s_len -%= 3;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s >> 18)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s >> 12)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s >> 6)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s >> 0)))];
                    d_ptr += 1;
                    d_len -%= 4;
                }
                if (!src_closed) {
                    o.status.repr = Status.suspension_short_read.repr;
                    continue :sw 1000;
                }
                if (s_len == 2) {
                    if (d_len < @as(usize, @bitCast(@as(isize, @intCast((if ((options & 2) != 0) @as(i32, 4) else 3)))))) {
                        o.status.repr = Status.suspension_short_write.repr;
                        continue :sw 1000;
                    }
                    const s_1: u32 = (@as(u32, peekU16BE(s_ptr))) << 8;
                    s_ptr += 2;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s_1 >> 18)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s_1 >> 12)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s_1 >> 6)))];
                    d_ptr += 1;
                    if ((options & 2) != 0) {
                        d_ptr[0] = '=';
                        d_ptr += 1;
                    }
                    o.status.repr = null;
                    continue :sw 1000;
                } else if (s_len == 1) {
                    if (d_len < @as(usize, @bitCast(@as(isize, @intCast((if ((options & 2) != 0) @as(i32, 4) else 2)))))) {
                        o.status.repr = Status.suspension_short_write.repr;
                        continue :sw 1000;
                    }
                    const s_2: u32 = (@as(u32, peekU8(s_ptr))) << 16;
                    s_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s_2 >> 18)))];
                    d_ptr += 1;
                    d_ptr[0] = alphabet[@as(usize, @intCast(63 & (s_2 >> 12)))];
                    d_ptr += 1;
                    if ((options & 2) != 0) {
                        d_ptr[0] = '=';
                        d_ptr += 1;
                        d_ptr[0] = '=';
                        d_ptr += 1;
                    }
                    o.status.repr = null;
                    continue :sw 1000;
                } else {
                    o.status.repr = null;
                    continue :sw 1000;
                }
                continue :sw 1000;
            },
            1000 => {
                o.num_dst = byteDistance(d_ptr, dst.ptr);
                o.num_src = byteDistance(s_ptr, src.ptr);
                return o;
            },
            else => unreachable,
        }
    }
};

pub const utf8 = struct {
    pub const BYTE_LENGTH__MIN_INCL = 1;
    pub const BYTE_LENGTH__MAX_INCL = 4;
    pub const BYTE_LENGTH_1__CODE_POINT__MIN_INCL = 0x00000000;
    pub const BYTE_LENGTH_1__CODE_POINT__MAX_INCL = 0x0000007F;
    pub const BYTE_LENGTH_2__CODE_POINT__MIN_INCL = 0x00000080;
    pub const BYTE_LENGTH_2__CODE_POINT__MAX_INCL = 0x000007FF;
    pub const BYTE_LENGTH_3__CODE_POINT__MIN_INCL = 0x00000800;
    pub const BYTE_LENGTH_3__CODE_POINT__MAX_INCL = 0x0000FFFF;
    pub const BYTE_LENGTH_4__CODE_POINT__MIN_INCL = 0x00010000;
    pub const BYTE_LENGTH_4__CODE_POINT__MAX_INCL = 0x0010FFFF;

    pub fn encode(dst: []u8, code_point: u32) usize {
        if (code_point <= 127) {
            if (dst.len >= 1) {
                dst.ptr[0] = @as(u8, @truncate(code_point));
                return 1;
            }
        } else if (code_point <= 2047) {
            if (dst.len >= 2) {
                dst.ptr[0] = @as(u8, @truncate(192 | (code_point >> 6)));
                dst.ptr[1] = @as(u8, @truncate(128 | ((code_point >> 0) & 63)));
                return 2;
            }
        } else if (code_point <= 65535) {
            if ((dst.len >= 3) and ((code_point < 55296) or (57343 < code_point))) {
                dst.ptr[0] = @as(u8, @truncate(224 | (code_point >> 12)));
                dst.ptr[1] = @as(u8, @truncate(128 | ((code_point >> 6) & 63)));
                dst.ptr[2] = @as(u8, @truncate(128 | ((code_point >> 0) & 63)));
                return 3;
            }
        } else if (code_point <= 1114111) {
            if (dst.len >= 4) {
                dst.ptr[0] = @as(u8, @truncate(240 | (code_point >> 18)));
                dst.ptr[1] = @as(u8, @truncate(128 | ((code_point >> 12) & 63)));
                dst.ptr[2] = @as(u8, @truncate(128 | ((code_point >> 6) & 63)));
                dst.ptr[3] = @as(u8, @truncate(128 | ((code_point >> 0) & 63)));
                return 4;
            }
        }
        return 0;
    }

    pub fn next(s_ptr: [*]const u8, s_len: usize) Utf8NextOutput {
        if (s_len == 0) {
            return makeUtf8NextOutput(0, 0);
        }
        var c: u32 = @as(u32, s_ptr[0]);
        switch (@as(i32, utf8_byte_length_minus_1[@as(usize, @intCast(c & 255))])) {
            0 => {
                return makeUtf8NextOutput(c, 1);
            },
            1 => __swp_2: {
                if (s_len < 2) {
                    break :__swp_2;
                }
                c = @as(u32, peekU16LE(s_ptr));
                if ((c & 49152) != 32768) {
                    break :__swp_2;
                }
                c = (1984 & (c << 6)) | (63 & (c >> 8));
                return makeUtf8NextOutput(c, 2);
            },
            2 => __swp_3: {
                if (s_len < 3) {
                    break :__swp_3;
                }
                c = peekU24LE(s_ptr);
                if ((c & 12632064) != 8421376) {
                    break :__swp_3;
                }
                c = ((61440 & (c << 12)) | (4032 & (c >> 2))) | (63 & (c >> 16));
                if ((c <= 2047) or ((55296 <= c) and (c <= 57343))) {
                    break :__swp_3;
                }
                return makeUtf8NextOutput(c, 3);
            },
            3 => __swp_4: {
                if (s_len < 4) {
                    break :__swp_4;
                }
                c = peekU32LE(s_ptr);
                if ((c & 3233857536) != 2155905024) {
                    break :__swp_4;
                }
                c = (((1835008 & (c << 18)) | (258048 & (c << 4))) | (4032 & (c >> 10))) | (63 & (c >> 24));
                if ((c <= 65535) or (1114112 <= c)) {
                    break :__swp_4;
                }
                return makeUtf8NextOutput(c, 4);
            },
            else => {},
        }
        return makeUtf8NextOutput(65533, 1);
    }

    pub fn nextFromEnd(s_ptr: [*]const u8, s_len: usize) Utf8NextOutput {
        if (s_len == 0) {
            return makeUtf8NextOutput(0, 0);
        }
        var ptr: [*]const u8 = s_ptr + (s_len -% 1);
        if (@as(i32, ptr[0]) < 128) {
            return makeUtf8NextOutput(@as(u32, ptr[0]), 1);
        } else if (@as(i32, ptr[0]) < 192) {
            const too_far: [*]const u8 = s_ptr + (if (s_len > 4) (s_len -% 4) else 0);
            var n: u32 = 1;
            while (ptr != too_far) {
                ptr -= 1;
                n +%= 1;
                if (@as(i32, ptr[0]) < 128) {
                    break;
                } else if (@as(i32, ptr[0]) < 192) {
                    continue;
                }
                const o: Utf8NextOutput = utf8.next(ptr, @as(usize, @intCast(n)));
                if (o.byte_length != n) {
                    break;
                }
                return o;
            }
        }
        return makeUtf8NextOutput(65533, 1);
    }

    pub fn longestValidPrefix(arg_s_ptr: [*]const u8, arg_s_len: usize) usize {
        var s_ptr: [*]const u8 = arg_s_ptr;
        var s_len: usize = arg_s_len;
        const original_len: usize = s_len;
        while (s_len > 0) {
            const o: Utf8NextOutput = utf8.next(s_ptr, s_len);
            if ((o.code_point > 127) and (o.byte_length == 1)) {
                break;
            }
            s_ptr += @as(usize, @intCast(o.byte_length));
            s_len -%= @as(usize, @intCast(o.byte_length));
        }
        return original_len -% s_len;
    }

    pub fn asciiLongestValidPrefix(s_ptr: [*]const u8, s_len: usize) usize {
        const original_ptr: [*]const u8 = s_ptr;
        var p: [*]const u8 = s_ptr;
        const q: [*]const u8 = s_ptr + s_len;
        while ((p != q) and ((@as(i32, p[0]) & 128) == 0)) : (p += 1) {}
        return byteDistance(p, original_ptr);
    }
};

pub const ieee754 = struct {
    pub fn fromF64ToU64(f: f64) u64 {
        return @bitCast(f);
    }

    pub fn fromU16ToF64(u: u16) f64 {
        var v: u64 = (@as(u64, @bitCast(@as(i64, @as(i32, u) & 32768)))) << 48;
        __do_1: {
            var exp: u64 = @as(u64, @bitCast(@as(i64, (@as(i32, u) >> 10) & 31)));
            var man: u64 = @as(u64, @bitCast(@as(i64, @as(i32, u) & 1023)));
            if (exp == 31) {
                exp = 2047;
            } else if (exp != 0) {
                exp +%= 1008;
            } else if (man != 0) {
                const clz: u32 = @as(u32, @clz(man));
                exp = @as(u64, 1062 -% clz);
                man = 1023 & (man << @intCast(clz -% 53));
            } else {
                break :__do_1;
            }
            v |= (exp << 52) | (man << 42);
        }
        return @bitCast(v);
    }

    pub fn fromU32ToF64(u: u32) f64 {
        return @as(f32, @bitCast(u));
    }

    pub fn fromU64ToF64(u: u64) f64 {
        return @bitCast(u);
    }

    pub fn fromF64ToU16Truncate(arg_f: f64) LossyValueU16 {
        var u: u64 = @bitCast(arg_f);
        const neg: u16 = @as(u16, @truncate((u >> 63) << 15));
        u &= 9223372036854775807;
        var exp: u64 = u >> 52;
        var man: u64 = u & 4503599627370495;
        if (exp == 2047) {
            if (man == 0) {
                var ret: LossyValueU16 = .{};
                ret.value = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, neg) | 31744))));
                ret.lossy = false;
                return ret;
            }
            var ret_1: LossyValueU16 = .{};
            ret_1.value = @as(u16, @bitCast(@as(i16, @truncate((@as(i32, neg) | 32255) | @as(i32, @as(u16, @truncate(man >> 42)))))));
            ret_1.lossy = false;
            return ret_1;
        } else if (exp > 1038) {
            var ret_2: LossyValueU16 = .{};
            ret_2.value = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, neg) | 31743))));
            ret_2.lossy = true;
            return ret_2;
        } else if (exp <= 998) {
            var ret_3: LossyValueU16 = .{};
            ret_3.value = neg;
            ret_3.lossy = u != 0;
            return ret_3;
        } else if (exp <= 1008) {
            man |= 4503599627370496;
            const shift: u32 = @as(u32, @truncate(1051 -% exp));
            const shifted_man: u64 = man >> @intCast(shift);
            var ret_4: LossyValueU16 = .{};
            ret_4.value = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, neg) | @as(i32, @as(u16, @truncate(shifted_man)))))));
            ret_4.lossy = (shifted_man << @intCast(shift)) != man;
            return ret_4;
        }
        exp = (exp -% 1008) << 10;
        var ret_5: LossyValueU16 = .{};
        ret_5.value = @as(u16, @bitCast(@as(i16, @truncate((@as(i32, neg) | @as(i32, @as(u16, @truncate(exp)))) | @as(i32, @as(u16, @truncate(man >> 42)))))));
        ret_5.lossy = (man << 22) != 0;
        return ret_5;
    }

    pub fn fromF64ToU32Truncate(arg_f: f64) LossyValueU32 {
        var u: u64 = @bitCast(arg_f);
        const neg: u32 = (@as(u32, @truncate(u >> 63))) << 31;
        u &= 9223372036854775807;
        var exp: u64 = u >> 52;
        var man: u64 = u & 4503599627370495;
        if (exp == 2047) {
            if (man == 0) {
                var ret: LossyValueU32 = .{};
                ret.value = neg | 2139095040;
                ret.lossy = false;
                return ret;
            }
            var ret_1: LossyValueU32 = .{};
            ret_1.value = (neg | 2143289343) | (@as(u32, @truncate(man >> 29)));
            ret_1.lossy = false;
            return ret_1;
        } else if (exp > 1150) {
            var ret_2: LossyValueU32 = .{};
            ret_2.value = neg | 2139095039;
            ret_2.lossy = true;
            return ret_2;
        } else if (exp <= 873) {
            var ret_3: LossyValueU32 = .{};
            ret_3.value = neg;
            ret_3.lossy = u != 0;
            return ret_3;
        } else if (exp <= 896) {
            man |= 4503599627370496;
            const shift: u32 = @as(u32, @truncate(926 -% exp));
            const shifted_man: u64 = man >> @intCast(shift);
            var ret_4: LossyValueU32 = .{};
            ret_4.value = neg | (@as(u32, @truncate(shifted_man)));
            ret_4.lossy = (shifted_man << @intCast(shift)) != man;
            return ret_4;
        }
        exp = (exp -% 896) << 23;
        var ret_5: LossyValueU32 = .{};
        ret_5.value = (neg | (@as(u32, @truncate(exp)))) | (@as(u32, @truncate(man >> 29)));
        ret_5.lossy = (man << 35) != 0;
        return ret_5;
    }
};

const hpd_left_shift: [65]u16 = .{
    0,     2048,  2049,  2051,  4102,  4105,  4109,  6162,  6167,  6173,  8228,  8235,  8243,  8252,  10310, 10320,
    10331, 12391, 12403, 12416, 14478, 14492, 14507, 14523, 16588, 16605, 16623, 18690, 18709, 18729, 20798, 20819,
    20841, 20864, 22936, 22960, 22985, 25059, 25085, 25112, 27188, 27216, 27245, 27275, 29354, 29385, 29417, 31498,
    31531, 31565, 33648, 33683, 33719, 33756, 35842, 35880, 35919, 38007, 38047, 38088, 40178, 1308,  1308,  1308,
    1308,
};
const powers_of_5: [1308]u8 = .{
    5, 2, 5, 1, 2, 5, 6, 2, 5, 3, 1, 2, 5, 1, 5, 6,
    2, 5, 7, 8, 1, 2, 5, 3, 9, 0, 6, 2, 5, 1, 9, 5,
    3, 1, 2, 5, 9, 7, 6, 5, 6, 2, 5, 4, 8, 8, 2, 8,
    1, 2, 5, 2, 4, 4, 1, 4, 0, 6, 2, 5, 1, 2, 2, 0,
    7, 0, 3, 1, 2, 5, 6, 1, 0, 3, 5, 1, 5, 6, 2, 5,
    3, 0, 5, 1, 7, 5, 7, 8, 1, 2, 5, 1, 5, 2, 5, 8,
    7, 8, 9, 0, 6, 2, 5, 7, 6, 2, 9, 3, 9, 4, 5, 3,
    1, 2, 5, 3, 8, 1, 4, 6, 9, 7, 2, 6, 5, 6, 2, 5,
    1, 9, 0, 7, 3, 4, 8, 6, 3, 2, 8, 1, 2, 5, 9, 5,
    3, 6, 7, 4, 3, 1, 6, 4, 0, 6, 2, 5, 4, 7, 6, 8,
    3, 7, 1, 5, 8, 2, 0, 3, 1, 2, 5, 2, 3, 8, 4, 1,
    8, 5, 7, 9, 1, 0, 1, 5, 6, 2, 5, 1, 1, 9, 2, 0,
    9, 2, 8, 9, 5, 5, 0, 7, 8, 1, 2, 5, 5, 9, 6, 0,
    4, 6, 4, 4, 7, 7, 5, 3, 9, 0, 6, 2, 5, 2, 9, 8,
    0, 2, 3, 2, 2, 3, 8, 7, 6, 9, 5, 3, 1, 2, 5, 1,
    4, 9, 0, 1, 1, 6, 1, 1, 9, 3, 8, 4, 7, 6, 5, 6,
    2, 5, 7, 4, 5, 0, 5, 8, 0, 5, 9, 6, 9, 2, 3, 8,
    2, 8, 1, 2, 5, 3, 7, 2, 5, 2, 9, 0, 2, 9, 8, 4,
    6, 1, 9, 1, 4, 0, 6, 2, 5, 1, 8, 6, 2, 6, 4, 5,
    1, 4, 9, 2, 3, 0, 9, 5, 7, 0, 3, 1, 2, 5, 9, 3,
    1, 3, 2, 2, 5, 7, 4, 6, 1, 5, 4, 7, 8, 5, 1, 5,
    6, 2, 5, 4, 6, 5, 6, 6, 1, 2, 8, 7, 3, 0, 7, 7,
    3, 9, 2, 5, 7, 8, 1, 2, 5, 2, 3, 2, 8, 3, 0, 6,
    4, 3, 6, 5, 3, 8, 6, 9, 6, 2, 8, 9, 0, 6, 2, 5,
    1, 1, 6, 4, 1, 5, 3, 2, 1, 8, 2, 6, 9, 3, 4, 8,
    1, 4, 4, 5, 3, 1, 2, 5, 5, 8, 2, 0, 7, 6, 6, 0,
    9, 1, 3, 4, 6, 7, 4, 0, 7, 2, 2, 6, 5, 6, 2, 5,
    2, 9, 1, 0, 3, 8, 3, 0, 4, 5, 6, 7, 3, 3, 7, 0,
    3, 6, 1, 3, 2, 8, 1, 2, 5, 1, 4, 5, 5, 1, 9, 1,
    5, 2, 2, 8, 3, 6, 6, 8, 5, 1, 8, 0, 6, 6, 4, 0,
    6, 2, 5, 7, 2, 7, 5, 9, 5, 7, 6, 1, 4, 1, 8, 3,
    4, 2, 5, 9, 0, 3, 3, 2, 0, 3, 1, 2, 5, 3, 6, 3,
    7, 9, 7, 8, 8, 0, 7, 0, 9, 1, 7, 1, 2, 9, 5, 1,
    6, 6, 0, 1, 5, 6, 2, 5, 1, 8, 1, 8, 9, 8, 9, 4,
    0, 3, 5, 4, 5, 8, 5, 6, 4, 7, 5, 8, 3, 0, 0, 7,
    8, 1, 2, 5, 9, 0, 9, 4, 9, 4, 7, 0, 1, 7, 7, 2,
    9, 2, 8, 2, 3, 7, 9, 1, 5, 0, 3, 9, 0, 6, 2, 5,
    4, 5, 4, 7, 4, 7, 3, 5, 0, 8, 8, 6, 4, 6, 4, 1,
    1, 8, 9, 5, 7, 5, 1, 9, 5, 3, 1, 2, 5, 2, 2, 7,
    3, 7, 3, 6, 7, 5, 4, 4, 3, 2, 3, 2, 0, 5, 9, 4,
    7, 8, 7, 5, 9, 7, 6, 5, 6, 2, 5, 1, 1, 3, 6, 8,
    6, 8, 3, 7, 7, 2, 1, 6, 1, 6, 0, 2, 9, 7, 3, 9,
    3, 7, 9, 8, 8, 2, 8, 1, 2, 5, 5, 6, 8, 4, 3, 4,
    1, 8, 8, 6, 0, 8, 0, 8, 0, 1, 4, 8, 6, 9, 6, 8,
    9, 9, 4, 1, 4, 0, 6, 2, 5, 2, 8, 4, 2, 1, 7, 0,
    9, 4, 3, 0, 4, 0, 4, 0, 0, 7, 4, 3, 4, 8, 4, 4,
    9, 7, 0, 7, 0, 3, 1, 2, 5, 1, 4, 2, 1, 0, 8, 5,
    4, 7, 1, 5, 2, 0, 2, 0, 0, 3, 7, 1, 7, 4, 2, 2,
    4, 8, 5, 3, 5, 1, 5, 6, 2, 5, 7, 1, 0, 5, 4, 2,
    7, 3, 5, 7, 6, 0, 1, 0, 0, 1, 8, 5, 8, 7, 1, 1,
    2, 4, 2, 6, 7, 5, 7, 8, 1, 2, 5, 3, 5, 5, 2, 7,
    1, 3, 6, 7, 8, 8, 0, 0, 5, 0, 0, 9, 2, 9, 3, 5,
    5, 6, 2, 1, 3, 3, 7, 8, 9, 0, 6, 2, 5, 1, 7, 7,
    6, 3, 5, 6, 8, 3, 9, 4, 0, 0, 2, 5, 0, 4, 6, 4,
    6, 7, 7, 8, 1, 0, 6, 6, 8, 9, 4, 5, 3, 1, 2, 5,
    8, 8, 8, 1, 7, 8, 4, 1, 9, 7, 0, 0, 1, 2, 5, 2,
    3, 2, 3, 3, 8, 9, 0, 5, 3, 3, 4, 4, 7, 2, 6, 5,
    6, 2, 5, 4, 4, 4, 0, 8, 9, 2, 0, 9, 8, 5, 0, 0,
    6, 2, 6, 1, 6, 1, 6, 9, 4, 5, 2, 6, 6, 7, 2, 3,
    6, 3, 2, 8, 1, 2, 5, 2, 2, 2, 0, 4, 4, 6, 0, 4,
    9, 2, 5, 0, 3, 1, 3, 0, 8, 0, 8, 4, 7, 2, 6, 3,
    3, 3, 6, 1, 8, 1, 6, 4, 0, 6, 2, 5, 1, 1, 1, 0,
    2, 2, 3, 0, 2, 4, 6, 2, 5, 1, 5, 6, 5, 4, 0, 4,
    2, 3, 6, 3, 1, 6, 6, 8, 0, 9, 0, 8, 2, 0, 3, 1,
    2, 5, 5, 5, 5, 1, 1, 1, 5, 1, 2, 3, 1, 2, 5, 7,
    8, 2, 7, 0, 2, 1, 1, 8, 1, 5, 8, 3, 4, 0, 4, 5,
    4, 1, 0, 1, 5, 6, 2, 5, 2, 7, 7, 5, 5, 5, 7, 5,
    6, 1, 5, 6, 2, 8, 9, 1, 3, 5, 1, 0, 5, 9, 0, 7,
    9, 1, 7, 0, 2, 2, 7, 0, 5, 0, 7, 8, 1, 2, 5, 1,
    3, 8, 7, 7, 7, 8, 7, 8, 0, 7, 8, 1, 4, 4, 5, 6,
    7, 5, 5, 2, 9, 5, 3, 9, 5, 8, 5, 1, 1, 3, 5, 2,
    5, 3, 9, 0, 6, 2, 5, 6, 9, 3, 8, 8, 9, 3, 9, 0,
    3, 9, 0, 7, 2, 2, 8, 3, 7, 7, 6, 4, 7, 6, 9, 7,
    9, 2, 5, 5, 6, 7, 6, 2, 6, 9, 5, 3, 1, 2, 5, 3,
    4, 6, 9, 4, 4, 6, 9, 5, 1, 9, 5, 3, 6, 1, 4, 1,
    8, 8, 8, 2, 3, 8, 4, 8, 9, 6, 2, 7, 8, 3, 8, 1,
    3, 4, 7, 6, 5, 6, 2, 5, 1, 7, 3, 4, 7, 2, 3, 4,
    7, 5, 9, 7, 6, 8, 0, 7, 0, 9, 4, 4, 1, 1, 9, 2,
    4, 4, 8, 1, 3, 9, 1, 9, 0, 6, 7, 3, 8, 2, 8, 1,
    2, 5, 8, 6, 7, 3, 6, 1, 7, 3, 7, 9, 8, 8, 4, 0,
    3, 5, 4, 7, 2, 0, 5, 9, 6, 2, 2, 4, 0, 6, 9, 5,
    9, 5, 3, 3, 6, 9, 1, 4, 0, 6, 2, 5,
};
const powers_of_10: [596][2]u64 = .{
    .{ 11949095260039733334, 10362995369334303659 },
    .{ 10324683056622278764, 12953744211667879574 },
    .{ 3682481783923072647, 16192180264584849468 },
    .{ 11524923151806696212, 10120112665365530917 },
    .{ 571095884476206553, 12650140831706913647 },
    .{ 14548927910877421904, 15812676039633642058 },
    .{ 13704765962725776594, 9882922524771026286 },
    .{ 7907585416552444934, 12353653155963782858 },
    .{ 661109733835780360, 15442066444954728573 },
    .{ 2719036592861056677, 9651291528096705358 },
    .{ 12622167777931096654, 12064114410120881697 },
    .{ 1942651667131707105, 15080143012651102122 },
    .{ 5825843310384704845, 9425089382906938826 },
    .{ 16505676174835656864, 11781361728633673532 },
    .{ 2185351144835019464, 14726702160792091916 },
    .{ 2731688931043774330, 18408377700990114895 },
    .{ 8624834609543440812, 11505236063118821809 },
    .{ 15392729280356688919, 14381545078898527261 },
    .{ 5405853545163697437, 17976931348623159077 },
    .{ 5684501474941004850, 11235582092889474423 },
    .{ 2493940825248868159, 14044477616111843029 },
    .{ 7729112049988473103, 17555597020139803786 },
    .{ 9442381049670183593, 10972248137587377366 },
    .{ 2579604275232953683, 13715310171984221708 },
    .{ 3224505344041192104, 17144137714980277135 },
    .{ 8932844867666826921, 10715086071862673209 },
    .{ 15777742103010921555, 13393857589828341511 },
    .{ 15110491610336264040, 16742321987285426889 },
    .{ 2526528228819083169, 10463951242053391806 },
    .{ 12381532322878629770, 13079939052566739757 },
    .{ 1641857348316123500, 16349923815708424697 },
    .{ 12555375888766046947, 10218702384817765435 },
    .{ 11082533842530170780, 12773377981022206794 },
    .{ 4629795266307937667, 15966722476277758493 },
    .{ 5199465050656154994, 9979201547673599058 },
    .{ 15722703350174969551, 12474001934591998822 },
    .{ 10430007150863936130, 15592502418239998528 },
    .{ 6518754469289960081, 9745314011399999080 },
    .{ 8148443086612450102, 12181642514249998850 },
    .{ 962181821410786819, 15227053142812498563 },
    .{ 16742264702877599426, 9516908214257811601 },
    .{ 7092772823314835570, 11896135267822264502 },
    .{ 18089338065998320271, 14870169084777830627 },
    .{ 8999993282035256217, 9293855677986144142 },
    .{ 2026619565689294464, 11617319597482680178 },
    .{ 11756646493966393888, 14521649496853350222 },
    .{ 5472436080603216552, 18152061871066687778 },
    .{ 8031958568804398249, 11345038669416679861 },
    .{ 14651634229432885715, 14181298336770849826 },
    .{ 9091170749936331336, 17726622920963562283 },
    .{ 3376138709496513133, 11079139325602226427 },
    .{ 18055231442152805128, 13848924157002783033 },
    .{ 8733981247408842698, 17311155196253478792 },
    .{ 5458738279630526686, 10819471997658424245 },
    .{ 11435108867965546262, 13524339997073030306 },
    .{ 5070514048102157020, 16905424996341287883 },
    .{ 863228270850154185, 10565890622713304927 },
    .{ 14914093393844856443, 13207363278391631158 },
    .{ 9419244705451294746, 16509204097989538948 },
    .{ 15110399977761835024, 10318252561243461842 },
    .{ 9664627935347517973, 12897815701554327303 },
    .{ 7469098900757009562, 16122269626942909129 },
    .{ 16197401859041600736, 10076418516839318205 },
    .{ 6411694268519837208, 12595523146049147757 },
    .{ 12626303854077184414, 15744403932561434696 },
    .{ 7891439908798240259, 9840252457850896685 },
    .{ 14475985904425188227, 12300315572313620856 },
    .{ 18094982380531485284, 15375394465392026070 },
    .{ 6697677969404790399, 9609621540870016294 },
    .{ 17595469498610763806, 12012026926087520367 },
    .{ 17382650854836066854, 15015033657609400459 },
    .{ 8558313775058847832, 9384396036005875287 },
    .{ 6086206200396171886, 11730495045007344109 },
    .{ 12219443768922602761, 14663118806259180136 },
    .{ 15274304711153253452, 18328898507823975170 },
    .{ 14158126462898171311, 11455561567389984481 },
    .{ 3862600023340550427, 14319451959237480602 },
    .{ 14051622066030463842, 17899314949046850752 },
    .{ 8782263791269039901, 11187071843154281720 },
    .{ 10977829739086299876, 13983839803942852150 },
    .{ 4498915137003099037, 17479799754928565188 },
    .{ 12035193997481712706, 10924874846830353242 },
    .{ 5820620459997365075, 13656093558537941553 },
    .{ 11887461593424094248, 17070116948172426941 },
    .{ 9735506505103752857, 10668823092607766838 },
    .{ 2946011094524915263, 13336028865759708548 },
    .{ 3682513868156144079, 16670036082199635685 },
    .{ 4607414176811284001, 10418772551374772303 },
    .{ 1147581702586717097, 13023465689218465379 },
    .{ 15269535183515560084, 16279332111523081723 },
    .{ 7237616480483531100, 10174582569701926077 },
    .{ 13658706619031801779, 12718228212127407596 },
    .{ 17073383273789752224, 15897785265159259495 },
    .{ 17588393573759676996, 9936115790724537184 },
    .{ 3538747893490044629, 12420144738405671481 },
    .{ 9035120885289943691, 15525180923007089351 },
    .{ 12564479580947296663, 9703238076879430844 },
    .{ 15705599476184120828, 12129047596099288555 },
    .{ 15020313326802763131, 15161309495124110694 },
    .{ 4776009810824339053, 9475818434452569184 },
    .{ 5970012263530423816, 11844773043065711480 },
    .{ 7462515329413029771, 14805966303832139350 },
    .{ 52386062455755702, 9253728939895087094 },
    .{ 9288854614924470436, 11567161174868858867 },
    .{ 6999382250228200141, 14458951468586073584 },
    .{ 8749227812785250177, 18073689335732591980 },
    .{ 14691639419845557168, 11296055834832869987 },
    .{ 13752863256379558556, 14120069793541087484 },
    .{ 17191079070474448196, 17650087241926359355 },
    .{ 8438581409832836170, 11031304526203974597 },
    .{ 15159912780718433117, 13789130657754968246 },
    .{ 9726518939043265588, 17236413322193710308 },
    .{ 15302446373756816800, 10772758326371068942 },
    .{ 9904685930341245193, 13465947907963836178 },
    .{ 3157485376071780683, 16832434884954795223 },
    .{ 8890957387685944783, 10520271803096747014 },
    .{ 1890324697752655170, 13150339753870933768 },
    .{ 2362905872190818963, 16437924692338667210 },
    .{ 6088502188546649756, 10273702932711667006 },
    .{ 16833999772538088003, 12842128665889583757 },
    .{ 7207441660390446292, 16052660832361979697 },
    .{ 16033866083812498692, 10032913020226237310 },
    .{ 10818960567910847557, 12541141275282796638 },
    .{ 4300328673033783639, 15676426594103495798 },
    .{ 16522763475928278486, 9797766621314684873 },
    .{ 6818396289628184396, 12247208276643356092 },
    .{ 8522995362035230495, 15309010345804195115 },
    .{ 3021029092058325107, 9568131466127621947 },
    .{ 17611344420355070096, 11960164332659527433 },
    .{ 8179122470161673908, 14950205415824409292 },
    .{ 14335323580705822000, 9343878384890255807 },
    .{ 13307468457454889596, 11679847981112819759 },
    .{ 12022649553391224092, 14599809976391024699 },
    .{ 10416625923311642211, 18249762470488780874 },
    .{ 11122077220497164286, 11406101544055488046 },
    .{ 4679224488766679549, 14257626930069360058 },
    .{ 15072402647813125244, 17822033662586700072 },
    .{ 9420251654883203278, 11138771039116687545 },
    .{ 16387000587031392001, 13923463798895859431 },
    .{ 15872064715361852097, 17404329748619824289 },
    .{ 3002511419460075705, 10877706092887390181 },
    .{ 8364825292752482535, 13597132616109237726 },
    .{ 1232659579085827361, 16996415770136547158 },
    .{ 14605470292210805812, 10622759856335341973 },
    .{ 4421779809981343554, 13278449820419177467 },
    .{ 915538744049291538, 16598062275523971834 },
    .{ 5183897733458195115, 10373788922202482396 },
    .{ 6479872166822743894, 12967236152753102995 },
    .{ 3488154190101041964, 16209045190941378744 },
    .{ 2180096368813151227, 10130653244338361715 },
    .{ 16560178516298602746, 12663316555422952143 },
    .{ 16088537126945865529, 15829145694278690179 },
    .{ 7749492695127472003, 9893216058924181362 },
    .{ 463493832054564196, 12366520073655226703 },
    .{ 14414425345350368957, 15458150092069033378 },
    .{ 13620701859271368502, 9661343807543145861 },
    .{ 3190819268807046916, 12076679759428932327 },
    .{ 17823582141290972357, 15095849699286165408 },
    .{ 11139738838306857723, 9434906062053853380 },
    .{ 13924673547883572154, 11793632577567316725 },
    .{ 3570783879572301480, 14742040721959145907 },
    .{ 18298537904747540562, 18427550902448932383 },
    .{ 18354115218108294707, 11517219314030582739 },
    .{ 18330958004207980480, 14396524142538228424 },
    .{ 4466953431550423984, 17995655178172785531 },
    .{ 486002885505321038, 11247284486357990957 },
    .{ 5219189625309039202, 14059105607947488696 },
    .{ 6523987031636299002, 17573882009934360870 },
    .{ 17912549950054850588, 10983676256208975543 },
    .{ 17779001419141175331, 13729595320261219429 },
    .{ 8388693718644305452, 17161994150326524287 },
    .{ 12160462601793772764, 10726246343954077679 },
    .{ 10588892233814828051, 13407807929942597099 },
    .{ 8624429273841147159, 16759759912428246374 },
    .{ 778582277723329070, 10474849945267653984 },
    .{ 973227847154161338, 13093562431584567480 },
    .{ 1216534808942701673, 16366953039480709350 },
    .{ 14595392310871352257, 10229345649675443343 },
    .{ 13632554370161802418, 12786682062094304179 },
    .{ 12429006944274865118, 15983352577617880224 },
    .{ 7768129340171790699, 9989595361011175140 },
    .{ 9710161675214738374, 12486994201263968925 },
    .{ 16749388112445810871, 15608742751579961156 },
    .{ 1244995533423855986, 9755464219737475723 },
    .{ 15391302472061983695, 12194330274671844653 },
    .{ 5404070034795315907, 15242912843339805817 },
    .{ 14906758817815542202, 9526820527087378635 },
    .{ 14021762503842039848, 11908525658859223294 },
    .{ 8303831092947774002, 14885657073574029118 },
    .{ 578208414664970847, 9303535670983768199 },
    .{ 14557818573613377271, 11629419588729710248 },
    .{ 18197273217016721589, 14536774485912137810 },
    .{ 13523219484416126178, 18170968107390172263 },
    .{ 15369541205401160717, 11356855067118857664 },
    .{ 765182433041899281, 14196068833898572081 },
    .{ 5568164059729762005, 17745086042373215101 },
    .{ 5785945546544795205, 11090678776483259438 },
    .{ 16455803970035769814, 13863348470604074297 },
    .{ 6734696907262548556, 17329185588255092872 },
    .{ 4209185567039092847, 10830740992659433045 },
    .{ 9873167977226253963, 13538426240824291306 },
    .{ 3118087934678041646, 16923032801030364133 },
    .{ 4254647968387469981, 10576895500643977583 },
    .{ 706623942056949572, 13221119375804971979 },
    .{ 14718337982853350677, 16526399219756214973 },
    .{ 11504804248497038125, 10328999512347634358 },
    .{ 5157633273766521849, 12911249390434542948 },
    .{ 6447041592208152311, 16139061738043178685 },
    .{ 6335244004343789146, 10086913586276986678 },
    .{ 17142427042284512241, 12608641982846233347 },
    .{ 16816347784428252397, 15760802478557791684 },
    .{ 1286845328412881940, 9850501549098619803 },
    .{ 15443614715798266137, 12313126936373274753 },
    .{ 5469460339465668959, 15391408670466593442 },
    .{ 8030098730593431003, 9619630419041620901 },
    .{ 14649309431669176658, 12024538023802026126 },
    .{ 9088264752731695015, 15030672529752532658 },
    .{ 10291851488884697288, 9394170331095332911 },
    .{ 8253128342678483706, 11742712913869166139 },
    .{ 5704724409920716729, 14678391142336457674 },
    .{ 16354277549255671720, 18347988927920572092 },
    .{ 998051431430019017, 11467493079950357558 },
    .{ 10470936326142299579, 14334366349937946947 },
    .{ 8476984389250486570, 17917957937422433684 },
    .{ 14521487280136329914, 11198723710889021052 },
    .{ 18151859100170412392, 13998404638611276315 },
    .{ 18078137856785627587, 17498005798264095394 },
    .{ 15910522178918405146, 10936253623915059621 },
    .{ 6053094668365842720, 13670317029893824527 },
    .{ 2954682317029915496, 17087896287367280659 },
    .{ 17987577512639554849, 10679935179604550411 },
    .{ 17872785872372055657, 13349918974505688014 },
    .{ 13117610303610293764, 16687398718132110018 },
    .{ 12810192458183821506, 10429624198832568761 },
    .{ 2177682517447613171, 13037030248540710952 },
    .{ 2722103146809516464, 16296287810675888690 },
    .{ 6313000485183335694, 10185179881672430431 },
    .{ 3279564588051781713, 12731474852090538039 },
    .{ 17934513790346890853, 15914343565113172548 },
    .{ 1985699082112030975, 9946464728195732843 },
    .{ 16317181907922202431, 12433080910244666053 },
    .{ 6561419329620589327, 15541351137805832567 },
    .{ 11018416108653950185, 9713344461128645354 },
    .{ 4549648098962661924, 12141680576410806693 },
    .{ 10298746142130715309, 15177100720513508366 },
    .{ 1825030320404309164, 9485687950320942729 },
    .{ 6892973918932774359, 11857109937901178411 },
    .{ 4004531380238580045, 14821387422376473014 },
    .{ 16337890167931276240, 9263367138985295633 },
    .{ 6587304654631931588, 11579208923731619542 },
    .{ 17457502855144690293, 14474011154664524427 },
    .{ 17210192550503474962, 18092513943330655534 },
    .{ 6144684325637283947, 11307821214581659709 },
    .{ 12292541425473992838, 14134776518227074636 },
    .{ 15365676781842491048, 17668470647783843295 },
    .{ 16521077016292638761, 11042794154864902059 },
    .{ 16039660251938410547, 13803492693581127574 },
    .{ 10826203278068237376, 17254365866976409468 },
    .{ 15989749085647424168, 10783978666860255917 },
    .{ 6152128301777116498, 13479973333575319897 },
    .{ 12301846395648783526, 16849966666969149871 },
    .{ 14606183024921571560, 10531229166855718669 },
    .{ 4422670725869800738, 13164036458569648337 },
    .{ 10140024425764638826, 16455045573212060421 },
    .{ 8643358275316593218, 10284403483257537763 },
    .{ 6192511825718353619, 12855504354071922204 },
    .{ 7740639782147942024, 16069380442589902755 },
    .{ 2532056854628769813, 10043362776618689222 },
    .{ 12388443105140738074, 12554203470773361527 },
    .{ 10873867862998534689, 15692754338466701909 },
    .{ 9102010423587778132, 9807971461541688693 },
    .{ 15989199047912110569, 12259964326927110866 },
    .{ 10763126773035362404, 15324955408658888583 },
    .{ 13644483260788183358, 9578097130411805364 },
    .{ 17055604075985229198, 11972621413014756705 },
    .{ 7484447039699372786, 14965776766268445882 },
    .{ 9289465418239495895, 9353610478917778676 },
    .{ 11611831772799369869, 11692013098647223345 },
    .{ 679731660717048624, 14615016373309029182 },
    .{ 10073036612751086588, 18268770466636286477 },
    .{ 8601490892183123069, 11417981541647679048 },
    .{ 10751863615228903837, 14272476927059598810 },
    .{ 4216457482181353988, 17840596158824498513 },
    .{ 14164500972431816002, 11150372599265311570 },
    .{ 8482254178684994195, 13937965749081639463 },
    .{ 5991131704928854840, 17422457186352049329 },
    .{ 15273672361649004035, 10889035741470030830 },
    .{ 9868718415206479236, 13611294676837538538 },
    .{ 3112525982153323237, 17014118346046923173 },
    .{ 4251171748059520975, 10633823966279326983 },
    .{ 702278666647013314, 13292279957849158729 },
    .{ 5489534351736154547, 16615349947311448411 },
    .{ 1125115960621402640, 10384593717069655257 },
    .{ 6018080969204141204, 12980742146337069071 },
    .{ 2910915193077788601, 16225927682921336339 },
    .{ 17960223060169475539, 10141204801825835211 },
    .{ 17838592806784456520, 12676506002282294014 },
    .{ 13074868971625794843, 15845632502852867518 },
    .{ 3560107088838733872, 9903520314283042199 },
    .{ 18285191916330581053, 12379400392853802748 },
    .{ 4409745821703674700, 15474250491067253436 },
    .{ 11979463175419572495, 9671406556917033397 },
    .{ 1139270913992301907, 12089258196146291747 },
    .{ 15259146697772541096, 15111572745182864683 },
    .{ 7231123676894144233, 9444732965739290427 },
    .{ 4427218577690292387, 11805916207174113034 },
    .{ 14757395258967641292, 14757395258967641292 },
    .{ 0, 9223372036854775808 },
    .{ 0, 11529215046068469760 },
    .{ 0, 14411518807585587200 },
    .{ 0, 18014398509481984000 },
    .{ 0, 11258999068426240000 },
    .{ 0, 14073748835532800000 },
    .{ 0, 17592186044416000000 },
    .{ 0, 10995116277760000000 },
    .{ 0, 13743895347200000000 },
    .{ 0, 17179869184000000000 },
    .{ 0, 10737418240000000000 },
    .{ 0, 13421772800000000000 },
    .{ 0, 16777216000000000000 },
    .{ 0, 10485760000000000000 },
    .{ 0, 13107200000000000000 },
    .{ 0, 16384000000000000000 },
    .{ 0, 10240000000000000000 },
    .{ 0, 12800000000000000000 },
    .{ 0, 16000000000000000000 },
    .{ 0, 10000000000000000000 },
    .{ 0, 12500000000000000000 },
    .{ 0, 15625000000000000000 },
    .{ 0, 9765625000000000000 },
    .{ 0, 12207031250000000000 },
    .{ 0, 15258789062500000000 },
    .{ 0, 9536743164062500000 },
    .{ 0, 11920928955078125000 },
    .{ 0, 14901161193847656250 },
    .{ 4611686018427387904, 9313225746154785156 },
    .{ 5764607523034234880, 11641532182693481445 },
    .{ 11817445422220181504, 14551915228366851806 },
    .{ 5548434740920451072, 18189894035458564758 },
    .{ 17302829768357445632, 11368683772161602973 },
    .{ 7793479155164643328, 14210854715202003717 },
    .{ 14353534962383192064, 17763568394002504646 },
    .{ 4359273333062107136, 11102230246251565404 },
    .{ 5449091666327633920, 13877787807814456755 },
    .{ 2199678564482154496, 17347234759768070944 },
    .{ 1374799102801346560, 10842021724855044340 },
    .{ 1718498878501683200, 13552527156068805425 },
    .{ 6759809616554491904, 16940658945086006781 },
    .{ 6530724019560251392, 10587911840678754238 },
    .{ 17386777061305090048, 13234889800848442797 },
    .{ 7898413271349198848, 16543612251060553497 },
    .{ 16465723340661719040, 10339757656912845935 },
    .{ 15970468157399760896, 12924697071141057419 },
    .{ 15351399178322313216, 16155871338926321774 },
    .{ 4982938468024057856, 10097419586828951109 },
    .{ 10840359103457460224, 12621774483536188886 },
    .{ 4327076842467049472, 15777218104420236108 },
    .{ 11927795063396681728, 9860761315262647567 },
    .{ 10298057810818464256, 12325951644078309459 },
    .{ 8260886245095692416, 15407439555097886824 },
    .{ 5163053903184807760, 9629649721936179265 },
    .{ 11065503397408397604, 12037062152420224081 },
    .{ 18443565265187884909, 15046327690525280101 },
    .{ 13833071299956122020, 9403954806578300063 },
    .{ 12679653106517764621, 11754943508222875079 },
    .{ 11237880364719817872, 14693679385278593849 },
    .{ 212292400617608628, 18367099231598242312 },
    .{ 132682750386005392, 11479437019748901445 },
    .{ 4777539456409894645, 14349296274686126806 },
    .{ 15195296357367144114, 17936620343357658507 },
    .{ 7191217214140771119, 11210387714598536567 },
    .{ 4377335499248575995, 14012984643248170709 },
    .{ 10083355392488107898, 17516230804060213386 },
    .{ 10913783138732455340, 10947644252537633366 },
    .{ 4418856886560793367, 13684555315672041708 },
    .{ 5523571108200991709, 17105694144590052135 },
    .{ 10369760970266701674, 10691058840368782584 },
    .{ 12962201212833377092, 13363823550460978230 },
    .{ 6979379479186945558, 16704779438076222788 },
    .{ 13585484211346616781, 10440487148797639242 },
    .{ 7758483227328495169, 13050608935997049053 },
    .{ 14309790052588006865, 16313261169996311316 },
    .{ 18166990819722280098, 10195788231247694572 },
    .{ 4261994450943298507, 12744735289059618216 },
    .{ 5327493063679123134, 15930919111324522770 },
    .{ 7941369183226839863, 9956824444577826731 },
    .{ 5315025460606161924, 12446030555722283414 },
    .{ 15867153862612478214, 15557538194652854267 },
    .{ 7611128154919104931, 9723461371658033917 },
    .{ 14125596212076269068, 12154326714572542396 },
    .{ 17656995265095336336, 15192908393215677995 },
    .{ 8729779031470891258, 9495567745759798747 },
    .{ 6300537770911226168, 11869459682199748434 },
    .{ 17099044250493808518, 14836824602749685542 },
    .{ 6075216638131242420, 9273015376718553464 },
    .{ 7594020797664053025, 11591269220898191830 },
    .{ 269153960225290473, 14489086526122739788 },
    .{ 336442450281613091, 18111358157653424735 },
    .{ 7127805559067090038, 11319598848533390459 },
    .{ 4298070930406474644, 14149498560666738074 },
    .{ 14595960699862869113, 17686873200833422592 },
    .{ 9122475437414293195, 11054295750520889120 },
    .{ 11403094296767866494, 13817869688151111400 },
    .{ 14253867870959833118, 17272337110188889250 },
    .{ 13520353437777283602, 10795210693868055781 },
    .{ 3065383741939440791, 13494013367335069727 },
    .{ 17666787732706464701, 16867516709168837158 },
    .{ 6430056314514152534, 10542197943230523224 },
    .{ 8037570393142690668, 13177747429038154030 },
    .{ 823590954573587527, 16472184286297692538 },
    .{ 5126430365035880108, 10295115178936057836 },
    .{ 6408037956294850135, 12868893973670072295 },
    .{ 3398361426941174765, 16086117467087590369 },
    .{ 13653190937906703988, 10053823416929743980 },
    .{ 17066488672383379985, 12567279271162179975 },
    .{ 16721424822051837077, 15709099088952724969 },
    .{ 3533361486141316317, 9818186930595453106 },
    .{ 13640073894531421205, 12272733663244316382 },
    .{ 7826720331309500698, 15340917079055395478 },
    .{ 280014188641050032, 9588073174409622174 },
    .{ 9573389772656088348, 11985091468012027717 },
    .{ 16578423234247498339, 14981364335015034646 },
    .{ 5749828502977298558, 9363352709384396654 },
    .{ 16410657665576399005, 11704190886730495817 },
    .{ 6678264026688335045, 14630238608413119772 },
    .{ 8347830033360418806, 18287798260516399715 },
    .{ 2911550761636567802, 11429873912822749822 },
    .{ 12862810488900485560, 14287342391028437277 },
    .{ 2243455055843443238, 17859177988785546597 },
    .{ 3708002419115845976, 11161986242990966623 },
    .{ 23317005467419566, 13952482803738708279 },
    .{ 13864204312116438170, 17440603504673385348 },
    .{ 17888499731927549664, 10900377190420865842 },
    .{ 13137252628054661272, 13625471488026082303 },
    .{ 11809879766640938686, 17031839360032602879 },
    .{ 14298703881791668535, 10644899600020376799 },
    .{ 13261693833812197764, 13306124500025470999 },
    .{ 11965431273837859301, 16632655625031838749 },
    .{ 9784237555362356015, 10395409765644899218 },
    .{ 3006924907348169211, 12994262207056124023 },
    .{ 17593714189467375226, 16242827758820155028 },
    .{ 1772699331562333708, 10151767349262596893 },
    .{ 6827560182880305039, 12689709186578246116 },
    .{ 8534450228600381299, 15862136483222807645 },
    .{ 7639874402088932264, 9913835302014254778 },
    .{ 326470965756389522, 12392294127517818473 },
    .{ 5019774725622874806, 15490367659397273091 },
    .{ 831516194300602802, 9681479787123295682 },
    .{ 10262767279730529310, 12101849733904119602 },
    .{ 3605087062808385830, 15127312167380149503 },
    .{ 9170708441896323000, 9454570104612593439 },
    .{ 6851699533943015846, 11818212630765741799 },
    .{ 3952938399001381903, 14772765788457177249 },
    .{ 13999801545444333449, 9232978617785735780 },
    .{ 17499751931805416812, 11541223272232169725 },
    .{ 8039631859474607303, 14426529090290212157 },
    .{ 14661225842770647033, 18033161362862765196 },
    .{ 18386638188586430203, 11270725851789228247 },
    .{ 18371611717305649850, 14088407314736535309 },
    .{ 9129456591349898601, 17610509143420669137 },
    .{ 17235125415662156385, 11006568214637918210 },
    .{ 12320534732722919674, 13758210268297397763 },
    .{ 10788982397476261688, 17197762835371747204 },
    .{ 15966486035277439363, 10748601772107342002 },
    .{ 10734735507242023396, 13435752215134177503 },
    .{ 8806733365625141341, 16794690268917721879 },
    .{ 12421737381156795194, 10496681418073576174 },
    .{ 6303799689591218185, 13120851772591970218 },
    .{ 17103121648843798539, 16401064715739962772 },
    .{ 1466078993672598279, 10250665447337476733 },
    .{ 6444284760518135752, 12813331809171845916 },
    .{ 8055355950647669691, 16016664761464807395 },
    .{ 2728754459941099604, 10010415475915504622 },
    .{ 12634315111781150314, 12513019344894380777 },
    .{ 1957835834444274180, 15641274181117975972 },
    .{ 10447019433382447170, 9775796363198734982 },
    .{ 3835402254873283155, 12219745453998418728 },
    .{ 4794252818591603944, 15274681817498023410 },
    .{ 7608094030047140369, 9546676135936264631 },
    .{ 4898431519131537557, 11933345169920330789 },
    .{ 10734725417341809851, 14916681462400413486 },
    .{ 2097517367411243253, 9322925914000258429 },
    .{ 7233582727691441970, 11653657392500323036 },
    .{ 9041978409614302462, 14567071740625403795 },
    .{ 6690786993590490174, 18208839675781754744 },
    .{ 4181741870994056359, 11380524797363596715 },
    .{ 615491320315182544, 14225655996704495894 },
    .{ 9992736187248753989, 17782069995880619867 },
    .{ 3939617107816777291, 11113793747425387417 },
    .{ 9536207403198359517, 13892242184281734271 },
    .{ 7308573235570561493, 17365302730352167839 },
    .{ 11485387299872682789, 10853314206470104899 },
    .{ 9745048106413465582, 13566642758087631124 },
    .{ 12181310133016831978, 16958303447609538905 },
    .{ 695789805494438130, 10598939654755961816 },
    .{ 869737256868047663, 13248674568444952270 },
    .{ 10310543607939835386, 16560843210556190337 },
    .{ 17973304801030866876, 10350527006597618960 },
    .{ 4019886927579031980, 12938158758247023701 },
    .{ 9636544677901177879, 16172698447808779626 },
    .{ 10634526442115624078, 10107936529880487266 },
    .{ 4069786015789754290, 12634920662350609083 },
    .{ 475546501309804958, 15793650827938261354 },
    .{ 4908902581746016003, 9871031767461413346 },
    .{ 15359500264037295811, 12338789709326766682 },
    .{ 9976003293191843956, 15423487136658458353 },
    .{ 17764217104313372233, 9639679460411536470 },
    .{ 12981899343536939483, 12049599325514420588 },
    .{ 16227374179421174354, 15061999156893025735 },
    .{ 17059637889779315827, 9413749473058141084 },
    .{ 2877803288514593168, 11767186841322676356 },
    .{ 3597254110643241460, 14708983551653345445 },
    .{ 9108253656731439729, 18386229439566681806 },
    .{ 1080972517029761926, 11491393399729176129 },
    .{ 5962901664714590312, 14364241749661470161 },
    .{ 12065313099320625794, 17955302187076837701 },
    .{ 9846663696289085073, 11222063866923023563 },
    .{ 7696643601933968437, 14027579833653779454 },
    .{ 397432465562684739, 17534474792067224318 },
    .{ 14083453346258841674, 10959046745042015198 },
    .{ 8380944645968776284, 13698808431302518998 },
    .{ 1252808770606194547, 17123510539128148748 },
    .{ 10006377518483647400, 10702194086955092967 },
    .{ 7896285879677171346, 13377742608693866209 },
    .{ 14482043368023852087, 16722178260867332761 },
    .{ 2133748077373825698, 10451361413042082976 },
    .{ 2667185096717282123, 13064201766302603720 },
    .{ 3333981370896602653, 16330252207878254650 },
    .{ 6695424375237764562, 10206407629923909156 },
    .{ 8369280469047205703, 12758009537404886445 },
    .{ 15073286604736395033, 15947511921756108056 },
    .{ 9420804127960246895, 9967194951097567535 },
    .{ 7164319141522920715, 12458993688871959419 },
    .{ 4343712908476262990, 15573742111089949274 },
    .{ 7326506586225052273, 9733588819431218296 },
    .{ 9158133232781315341, 12166986024289022870 },
    .{ 2224294504121868368, 15208732530361278588 },
    .{ 10613556101930943538, 9505457831475799117 },
    .{ 17878631145841067327, 11881822289344748896 },
    .{ 3901544858591782542, 14852277861680936121 },
    .{ 13967680582688333849, 9282673663550585075 },
    .{ 12847914709933029407, 11603342079438231344 },
    .{ 16059893387416286759, 14504177599297789180 },
    .{ 1628122660560806833, 18130221999122236476 },
    .{ 10240948699705280078, 11331388749451397797 },
    .{ 17412871893058988002, 14164235936814247246 },
    .{ 12542717829468959195, 17705294921017809058 },
    .{ 12450884661845487401, 11065809325636130661 },
    .{ 1728547772024695539, 13832261657045163327 },
    .{ 15995742770313033136, 17290327071306454158 },
    .{ 5385653213018257806, 10806454419566533849 },
    .{ 11343752534700210161, 13508068024458167311 },
    .{ 9568004649947874797, 16885085030572709139 },
    .{ 3674159897003727796, 10553178144107943212 },
    .{ 4592699871254659745, 13191472680134929015 },
    .{ 1129188820640936778, 16489340850168661269 },
    .{ 3011586022114279438, 10305838031355413293 },
    .{ 8376168546070237202, 12882297539194266616 },
    .{ 10470210682587796502, 16102871923992833270 },
    .{ 1932195658189984910, 10064294952495520794 },
    .{ 11638616609592256945, 12580368690619400992 },
    .{ 14548270761990321182, 15725460863274251240 },
    .{ 9092669226243950738, 9828413039546407025 },
    .{ 15977522551232326327, 12285516299433008781 },
    .{ 6136845133758244197, 15356895374291260977 },
    .{ 15364743254667372383, 9598059608932038110 },
    .{ 9982557031479439671, 11997574511165047638 },
    .{ 3254824252494523781, 14996968138956309548 },
    .{ 11257637194663853171, 9373105086847693467 },
    .{ 9460360474902428559, 11716381358559616834 },
    .{ 2602078556773259891, 14645476698199521043 },
    .{ 17087656251248738576, 18306845872749401303 },
    .{ 17597314184671543466, 11441778670468375814 },
    .{ 12773270693984653525, 14302223338085469768 },
    .{ 15966588367480816906, 17877779172606837210 },
    .{ 14590803748102898470, 11173611982879273256 },
    .{ 18238504685128623088, 13967014978599091570 },
    .{ 13574758819556003052, 17458768723248864463 },
    .{ 15401753289863583763, 10911730452030540289 },
    .{ 5417133557047315992, 13639663065038175362 },
    .{ 15994788983163920798, 17049578831297719202 },
    .{ 14608429132904838403, 10655986769561074501 },
    .{ 4425478360848884291, 13319983461951343127 },
    .{ 920161932633717460, 16649979327439178909 },
    .{ 2880944217109767365, 10406237079649486818 },
    .{ 12824552308241985014, 13007796349561858522 },
    .{ 6807318348447705459, 16259745436952323153 },
    .{ 15783789013848285672, 10162340898095201970 },
    .{ 10506364230455581282, 12702926122619002463 },
    .{ 8521269269642088699, 15878657653273753079 },
    .{ 12243322321167387293, 9924161033296095674 },
    .{ 6080780864604458308, 12405201291620119593 },
    .{ 12212662099182960789, 15506501614525149491 },
    .{ 5327070802775656541, 9691563509078218432 },
    .{ 6658838503469570676, 12114454386347773040 },
    .{ 8323548129336963345, 15143067982934716300 },
};
const f64_powers_of_10: [23]f64 = .{
    1,       10,      100,     1000,    1.0E+4,  1.0E+5,  1.0E+6,  1.0E+7, 1.0E+8, 1.0E+9, 1.0E+10, 1.0E+11, 1.0E+12, 1.0E+13, 1.0E+14, 1.0E+15,
    1.0E+16, 1.0E+17, 1.0E+18, 1.0E+19, 1.0E+20, 1.0E+21, 1.0E+22,
};
const parse_number_decimal_digits: [256]u8 = .{
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
};
const parse_number_hexadecimal_digits: [256]u8 = .{
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 0, 0, 0, 0, 0, 0,
    0,   138, 139, 140, 141, 142, 143, 0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   138, 139, 140, 141, 142, 143, 0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
};
const encode_base16: [16]u8 = .{ 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 65, 66, 67, 68, 69, 70 };
const render_number_first_hundred: [200]u8 = .{
    48, 48, 48, 49, 48, 50, 48, 51, 48, 52, 48, 53, 48, 54, 48, 55,
    48, 56, 48, 57, 49, 48, 49, 49, 49, 50, 49, 51, 49, 52, 49, 53,
    49, 54, 49, 55, 49, 56, 49, 57, 50, 48, 50, 49, 50, 50, 50, 51,
    50, 52, 50, 53, 50, 54, 50, 55, 50, 56, 50, 57, 51, 48, 51, 49,
    51, 50, 51, 51, 51, 52, 51, 53, 51, 54, 51, 55, 51, 56, 51, 57,
    52, 48, 52, 49, 52, 50, 52, 51, 52, 52, 52, 53, 52, 54, 52, 55,
    52, 56, 52, 57, 53, 48, 53, 49, 53, 50, 53, 51, 53, 52, 53, 53,
    53, 54, 53, 55, 53, 56, 53, 57, 54, 48, 54, 49, 54, 50, 54, 51,
    54, 52, 54, 53, 54, 54, 54, 55, 54, 56, 54, 57, 55, 48, 55, 49,
    55, 50, 55, 51, 55, 52, 55, 53, 55, 54, 55, 55, 55, 56, 55, 57,
    56, 48, 56, 49, 56, 50, 56, 51, 56, 52, 56, 53, 56, 54, 56, 55,
    56, 56, 56, 57, 57, 48, 57, 49, 57, 50, 57, 51, 57, 52, 57, 53,
    57, 54, 57, 55, 57, 56, 57, 57,
};
const base64_decode_std: [256]u8 = .{
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 62,  128, 128, 128, 63,
    52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  128, 128, 128, 128, 128, 128,
    128, 0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   10,  11,  12,  13,  14,
    15,  16,  17,  18,  19,  20,  21,  22,  23,  24,  25,  128, 128, 128, 128, 128,
    128, 26,  27,  28,  29,  30,  31,  32,  33,  34,  35,  36,  37,  38,  39,  40,
    41,  42,  43,  44,  45,  46,  47,  48,  49,  50,  51,  128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
};
const base64_decode_url: [256]u8 = .{
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 62,  128, 128,
    52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  128, 128, 128, 128, 128, 128,
    128, 0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   10,  11,  12,  13,  14,
    15,  16,  17,  18,  19,  20,  21,  22,  23,  24,  25,  128, 128, 128, 128, 63,
    128, 26,  27,  28,  29,  30,  31,  32,  33,  34,  35,  36,  37,  38,  39,  40,
    41,  42,  43,  44,  45,  46,  47,  48,  49,  50,  51,  128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
    128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
};
const base64_encode_std: [64]u8 = .{
    65,  66,  67,  68,  69,  70,  71,  72,  73,  74,  75,  76,  77,  78,  79,  80,
    81,  82,  83,  84,  85,  86,  87,  88,  89,  90,  97,  98,  99,  100, 101, 102,
    103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118,
    119, 120, 121, 122, 48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  43,  47,
};
const base64_encode_url: [64]u8 = .{
    65,  66,  67,  68,  69,  70,  71,  72,  73,  74,  75,  76,  77,  78,  79,  80,
    81,  82,  83,  84,  85,  86,  87,  88,  89,  90,  97,  98,  99,  100, 101, 102,
    103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118,
    119, 120, 121, 122, 48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  45,  95,
};

const utf8_byte_length_minus_1: [256]u8 = .{
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,  0,  0,  0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    64,  64,  64, 64, 64, 64,  64,  64,  64,  64,  64,  64,  64,  64,  64,  64,
    64,  64,  64, 64, 64, 64,  64,  64,  64,  64,  64,  64,  64,  64,  64,  64,
    64,  64,  64, 64, 64, 64,  64,  64,  64,  64,  64,  64,  64,  64,  64,  64,
    64,  64,  64, 64, 64, 64,  64,  64,  64,  64,  64,  64,  64,  64,  64,  64,
    128, 128, 1,  1,  1,  1,   1,   1,   1,   1,   1,   1,   1,   1,   1,   1,
    1,   1,   1,  1,  1,  1,   1,   1,   1,   1,   1,   1,   1,   1,   1,   1,
    2,   2,   2,  2,  2,  2,   2,   2,   2,   2,   2,   2,   2,   2,   2,   2,
    3,   3,   3,  3,  3,  128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128,
};

fn privParseNumberF64EiselLemire(arg_man: u64, exp10: i32) i64 {
    var man: u64 = arg_man;
    const po10: [*]const u64 = powers_of_10[@as(usize, @bitCast(@as(isize, @intCast(exp10 + 307))))][0..].ptr;
    const clz: u32 = @as(u32, @clz(man));
    man <<= @intCast(clz);
    var ret_exp2: u64 = (@as(u64, @bitCast(@as(i64, ((217706 * exp10) >> 16) + 1087)))) -% (@as(u64, clz));
    const x: MultiplyU64Output = multiplyU64(man, po10[1]);
    var x_hi: u64 = x.hi;
    var x_lo: u64 = x.lo;
    if (((x_hi & 511) == 511) and ((x_lo +% man) < man)) {
        const y: MultiplyU64Output = multiplyU64(man, po10[0]);
        const y_hi: u64 = y.hi;
        const y_lo: u64 = y.lo;
        var merged_hi: u64 = x_hi;
        const merged_lo: u64 = x_lo +% y_hi;
        if (merged_lo < x_lo) {
            merged_hi +%= 1;
        }
        if ((((merged_hi & 511) == 511) and ((merged_lo +% 1) == 0)) and ((y_lo +% man) < man)) {
            return -1;
        }
        x_hi = merged_hi;
        x_lo = merged_lo;
    }
    const msb: u64 = x_hi >> 63;
    var ret_mantissa: u64 = x_hi >> @intCast(msb +% 9);
    ret_exp2 -%= 1 ^ msb;
    if (((x_lo == 0) and ((x_hi & 511) == 0)) and ((ret_mantissa & 3) == 1)) {
        return -1;
    }
    ret_mantissa +%= ret_mantissa & 1;
    ret_mantissa >>= 1;
    if ((ret_mantissa >> 53) > 0) {
        ret_mantissa >>= 1;
        ret_exp2 +%= 1;
    }
    ret_mantissa &= 4503599627370495;
    return @as(i64, @bitCast(ret_mantissa | (ret_exp2 << 52)));
}

fn privParseNumberF64Special(s: []const u8, options: u32) ResultF64 {
    sw: switch (@as(u32, 900)) {
        900 => {
            if ((options & 32) != 0) {
                continue :sw 1000;
            }
            const allow_underscores: bool = (options & 2) != 0;
            var p: [*]const u8 = s.ptr;
            const q: [*]const u8 = s.ptr + s.len;
            while (((allow_underscores and (@intFromPtr(p) < @intFromPtr(q))) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
            if (@intFromPtr(p) >= @intFromPtr(q)) {
                continue :sw 1000;
            }
            var negative: bool = false;
            __do_2: {
                if ((@as(i32, p[0]) == '+')) {
                    p += 1;
                } else if ((@as(i32, p[0]) == '-')) {
                    negative = true;
                    p += 1;
                } else {
                    break :__do_2;
                }
                while (((allow_underscores and (@intFromPtr(p) < @intFromPtr(q))) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
            }
            if (@intFromPtr(p) >= @intFromPtr(q)) {
                continue :sw 1000;
            }
            var nan: bool = false;
            switch (@as(i32, p[0])) {
                'I', 'i' => __swp_3: {
                    if (((((ptrDiffU8(q, p)) < 3) or ((@as(i32, p[1]) != 'N') and (@as(i32, p[1]) != 'n'))) or ((@as(i32, p[2]) != 'F') and (@as(i32, p[2]) != 'f')))) {
                        continue :sw 1000;
                    }
                    p += 3;
                    if (((@intFromPtr(p) >= @intFromPtr(q)) or (@as(i32, p[0]) == '_'))) {
                        break :__swp_3;
                    } else if ((((((((ptrDiffU8(q, p)) < 5) or ((@as(i32, p[0]) != 'I') and (@as(i32, p[0]) != 'i'))) or ((@as(i32, p[1]) != 'N') and (@as(i32, p[1]) != 'n'))) or ((@as(i32, p[2]) != 'I') and (@as(i32, p[2]) != 'i'))) or ((@as(i32, p[3]) != 'T') and (@as(i32, p[3]) != 't'))) or ((@as(i32, p[4]) != 'Y') and (@as(i32, p[4]) != 'y')))) {
                        continue :sw 1000;
                    }
                    p += 5;
                    if (((@intFromPtr(p) >= @intFromPtr(q)) or (@as(i32, p[0]) == '_'))) {
                        break :__swp_3;
                    }
                    continue :sw 1000;
                },
                'N', 'n' => __swp_4: {
                    if (((((ptrDiffU8(q, p)) < 3) or ((@as(i32, p[1]) != 'A') and (@as(i32, p[1]) != 'a'))) or ((@as(i32, p[2]) != 'N') and (@as(i32, p[2]) != 'n')))) {
                        continue :sw 1000;
                    }
                    p += 3;
                    if (((@intFromPtr(p) >= @intFromPtr(q)) or (@as(i32, p[0]) == '_'))) {
                        nan = true;
                        break :__swp_4;
                    }
                    continue :sw 1000;
                },
                else => {
                    continue :sw 1000;
                },
            }
            while (((allow_underscores and (@intFromPtr(p) < @intFromPtr(q))) and (@as(i32, p[0]) == '_'))) : (p += 1) {}
            if (p != q) {
                continue :sw 1000;
            }
            var ret: ResultF64 = .{};
            ret.status.repr = null;
            ret.value = ieee754.fromU64ToF64(@as(u64, @bitCast((if (nan) @as(i64, 9223372036854775807) else 9218868437227405312))) | (if (negative) @as(u64, 9223372036854775808) else 0));
            return ret;
        },
        1000 => {
            var ret_1: ResultF64 = .{};
            ret_1.status.repr = Status.error_bad_argument.repr;
            ret_1.value = @as(f64, @floatFromInt(0));
            return ret_1;
        },
        else => unreachable,
    }
}

fn privIsDecimalDigit(c: u8) bool {
    return (('0' <= @as(i32, c)) and (@as(i32, c) <= '9'));
}

fn privRenderInf(dst: []u8, neg: bool, options: u32) usize {
    if (neg) {
        if (dst.len < 4) {
            return 0;
        }
        pokeU32LE(dst.ptr, 1718503725);
        return 4;
    }
    if ((options & 512) != 0) {
        if (dst.len < 4) {
            return 0;
        }
        pokeU32LE(dst.ptr, 1718503723);
        return 4;
    }
    if (dst.len < 3) {
        return 0;
    }
    pokeU24LE(dst.ptr, 6712905);
    return 3;
}

fn privRenderNan(dst: []u8) usize {
    if (dst.len < 3) {
        return 0;
    }
    pokeU24LE(dst.ptr, 5136718);
    return 3;
}

fn privRenderNumberU64(dst: []u8, magnitude: u64, options: u32, negative: bool) usize {
    // Emit digit pairs from right to left. Stage the complete representation
    // so a short destination stays unchanged.
    var buf: [21]u8 = undefined;
    var start: usize = buf.len;
    var remaining = magnitude;
    while (remaining >= 100) : (remaining /= 100) {
        const pair: usize = @intCast(2 * (remaining % 100));
        start -= 2;
        @memcpy(buf[start..][0..2], render_number_first_hundred[pair..][0..2]);
    }
    if (remaining < 10) {
        start -= 1;
        buf[start] = '0' + @as(u8, @intCast(remaining));
    } else {
        const pair: usize = @intCast(2 * remaining);
        start -= 2;
        @memcpy(buf[start..][0..2], render_number_first_hundred[pair..][0..2]);
    }
    if (negative or options & strconv.RENDER_NUMBER_XXX__LEADING_PLUS_SIGN != 0) {
        start -= 1;
        buf[start] = if (negative) '-' else '+';
    }
    const n = buf.len - start;
    if (n > dst.len) return 0;
    const offset = if (options & strconv.RENDER_NUMBER_XXX__ALIGN_RIGHT != 0) dst.len - n else 0;
    @memcpy(dst[offset..][0..n], buf[start..]);
    return n;
}
