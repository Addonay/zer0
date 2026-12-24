// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const base = @import("base.zig");
const PixelBlend = base.PixelBlend;
const PixelBuffer = base.PixelBuffer;
const PixelFormat = base.PixelFormat;
const PixelSwizzler = base.PixelSwizzler;
const PixelSwizzlerFunc = base.PixelSwizzlerFunc;
const RectIEU32 = base.RectIEU32;
const SwizzleYccConvert3Func = base.SwizzleYccConvert3Func;
const SwizzleYccConvert4Func = base.SwizzleYccConvert4Func;
const SwizzleYccUpsampleFunc = base.SwizzleYccUpsampleFunc;
const color = base.color;
const emptyMutPtr = base.emptyMutPtr;
const peekU16BE = base.peekU16BE;
const peekU16LE = base.peekU16LE;
const peekU24BE = base.peekU24BE;
const peekU24LE = base.peekU24LE;
const peekU32LE = base.peekU32LE;
const peekU64LE = base.peekU64LE;
const pokeU16LE = base.pokeU16LE;
const pokeU24LE = base.pokeU24LE;
const pokeU32LE = base.pokeU32LE;
const pokeU64LE = base.pokeU64LE;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const ptrAddSigned = base.ptrAddSigned;

pub const swizzle_ycc__upsample_funcs: [4][4]?SwizzleYccUpsampleFunc = .{
    .{ privSwizzleYccUpsampleInvH1vnBox, privSwizzleYccUpsampleInvH1vnBox, privSwizzleYccUpsampleInvH1vnBox, privSwizzleYccUpsampleInvH1vnBox },
    .{ privSwizzleYccUpsampleInvH2vnBox, privSwizzleYccUpsampleInvH2vnBox, privSwizzleYccUpsampleInvH2vnBox, privSwizzleYccUpsampleInvH2vnBox },
    .{ privSwizzleYccUpsampleInvH3vnBox, privSwizzleYccUpsampleInvH3vnBox, privSwizzleYccUpsampleInvH3vnBox, privSwizzleYccUpsampleInvH3vnBox },
    .{ privSwizzleYccUpsampleInvH4vnBox, privSwizzleYccUpsampleInvH4vnBox, privSwizzleYccUpsampleInvH4vnBox, privSwizzleYccUpsampleInvH4vnBox },
};

fn privColorU64AsColorU32SwapU32ArgbAbgr(c: u64) u32 {
    const a: u32 = @as(u32, @truncate(255 & (c >> 56)));
    const r: u32 = @as(u32, @truncate(255 & (c >> 40)));
    const g: u32 = @as(u32, @truncate(255 & (c >> 24)));
    const b: u32 = @as(u32, @truncate(255 & (c >> 8)));
    return (((a << 24) | (b << 16)) | (g << 8)) | (r << 0);
}

pub fn privPixelBufferSetColorU32FillRectXx(pb: *PixelBuffer, arg_rect: RectIEU32, p_color: u16) void {
    var rect: RectIEU32 = arg_rect;
    const stride: usize = pb.state.planes[0].stride;
    const width: u32 = rect.width();
    if ((stride == (2 *% (@as(u64, width)))) and (rect.min_incl_x == 0)) {
        var ptr: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(rect.min_incl_y))));
        const height: u32 = rect.height();
        var n: usize = 0;
        {
            n = (@as(usize, @intCast(width))) *% (@as(usize, @intCast(height)));
            while (n > 0) : (n -%= 1) {
                pokeU16LE(ptr, p_color);
                ptr += 2;
            }
        }
        return;
    }
    var y: u32 = 0;
    {
        y = rect.min_incl_y;
        while (y < rect.max_excl_y) : (y +%= 1) {
            var ptr_1: [*]u8 = (pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))))) + (2 *% (@as(usize, @intCast(rect.min_incl_x))));
            var n_1: u32 = 0;
            {
                n_1 = width;
                while (n_1 > 0) : (n_1 -%= 1) {
                    pokeU16LE(ptr_1, p_color);
                    ptr_1 += 2;
                }
            }
        }
    }
}

pub fn privPixelBufferSetColorU32FillRectXxx(pb: *PixelBuffer, arg_rect: RectIEU32, p_color: u32) void {
    var rect: RectIEU32 = arg_rect;
    const stride: usize = pb.state.planes[0].stride;
    const width: u32 = rect.width();
    if ((stride == (3 *% (@as(u64, width)))) and (rect.min_incl_x == 0)) {
        var ptr: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(rect.min_incl_y))));
        const height: u32 = rect.height();
        var n: usize = 0;
        {
            n = (@as(usize, @intCast(width))) *% (@as(usize, @intCast(height)));
            while (n > 0) : (n -%= 1) {
                pokeU24LE(ptr, p_color);
                ptr += 3;
            }
        }
        return;
    }
    var y: u32 = 0;
    {
        y = rect.min_incl_y;
        while (y < rect.max_excl_y) : (y +%= 1) {
            var ptr_1: [*]u8 = (pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))))) + (3 *% (@as(usize, @intCast(rect.min_incl_x))));
            var n_1: u32 = 0;
            {
                n_1 = width;
                while (n_1 > 0) : (n_1 -%= 1) {
                    pokeU24LE(ptr_1, p_color);
                    ptr_1 += 3;
                }
            }
        }
    }
}

pub fn privPixelBufferSetColorU32FillRectXxxx(pb: *PixelBuffer, arg_rect: RectIEU32, p_color: u32) void {
    var rect: RectIEU32 = arg_rect;
    const stride: usize = pb.state.planes[0].stride;
    const width: u32 = rect.width();
    if ((stride == (4 *% (@as(u64, width)))) and (rect.min_incl_x == 0)) {
        var ptr: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(rect.min_incl_y))));
        const height: u32 = rect.height();
        var n: usize = 0;
        {
            n = (@as(usize, @intCast(width))) *% (@as(usize, @intCast(height)));
            while (n > 0) : (n -%= 1) {
                pokeU32LE(ptr, p_color);
                ptr += 4;
            }
        }
        return;
    }
    var y: u32 = 0;
    {
        y = rect.min_incl_y;
        while (y < rect.max_excl_y) : (y +%= 1) {
            var ptr_1: [*]u8 = (pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))))) + (4 *% (@as(usize, @intCast(rect.min_incl_x))));
            var n_1: u32 = 0;
            {
                n_1 = width;
                while (n_1 > 0) : (n_1 -%= 1) {
                    pokeU32LE(ptr_1, p_color);
                    ptr_1 += 4;
                }
            }
        }
    }
}

pub fn privPixelBufferSetColorU32FillRectXxxxxxxx(pb: *PixelBuffer, arg_rect: RectIEU32, p_color: u64) void {
    var rect: RectIEU32 = arg_rect;
    const stride: usize = pb.state.planes[0].stride;
    const width: u32 = rect.width();
    if ((stride == (8 *% (@as(u64, width)))) and (rect.min_incl_x == 0)) {
        var ptr: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(rect.min_incl_y))));
        const height: u32 = rect.height();
        var n: usize = 0;
        {
            n = (@as(usize, @intCast(width))) *% (@as(usize, @intCast(height)));
            while (n > 0) : (n -%= 1) {
                pokeU64LE(ptr, p_color);
                ptr += 8;
            }
        }
        return;
    }
    var y: u32 = 0;
    {
        y = rect.min_incl_y;
        while (y < rect.max_excl_y) : (y +%= 1) {
            var ptr_1: [*]u8 = (pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))))) + (8 *% (@as(usize, @intCast(rect.min_incl_x))));
            var n_1: u32 = 0;
            {
                n_1 = width;
                while (n_1 > 0) : (n_1 -%= 1) {
                    pokeU64LE(ptr_1, p_color);
                    ptr_1 += 8;
                }
            }
        }
    }
}

pub fn privCompositeNonpremulNonpremulU32Axxx(dst_nonpremul: u32, src_nonpremul: u32) u32 {
    var da: u32 = 257 *% (255 & (dst_nonpremul >> 24));
    if (da == 0) {
        return src_nonpremul;
    }
    var dr: u32 = 257 *% (255 & (dst_nonpremul >> 16));
    var dg: u32 = 257 *% (255 & (dst_nonpremul >> 8));
    var db: u32 = 257 *% (255 & (dst_nonpremul >> 0));
    const sa: u32 = 257 *% (255 & (src_nonpremul >> 24));
    const sr: u32 = 257 *% (255 & (src_nonpremul >> 16));
    const sg: u32 = 257 *% (255 & (src_nonpremul >> 8));
    const sb: u32 = 257 *% (255 & (src_nonpremul >> 0));
    dr = (dr *% da) / 65535;
    dg = (dg *% da) / 65535;
    db = (db *% da) / 65535;
    const ia: u32 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = ((sr *% sa) +% (dr *% ia)) / 65535;
    dg = ((sg *% sa) +% (dg *% ia)) / 65535;
    db = ((sb *% sa) +% (db *% ia)) / 65535;
    if (da != 0) {
        dr = (dr *% 65535) / da;
        dg = (dg *% 65535) / da;
        db = (db *% 65535) / da;
    }
    da >>= 8;
    dr >>= 8;
    dg >>= 8;
    db >>= 8;
    return (((db << 0) | (dg << 8)) | (dr << 16)) | (da << 24);
}

pub fn privCompositeNonpremulNonpremulU64Axxx(dst_nonpremul: u64, src_nonpremul: u64) u64 {
    var da: u64 = 65535 & (dst_nonpremul >> 48);
    if (da == 0) {
        return src_nonpremul;
    }
    var dr: u64 = 65535 & (dst_nonpremul >> 32);
    var dg: u64 = 65535 & (dst_nonpremul >> 16);
    var db: u64 = 65535 & (dst_nonpremul >> 0);
    const sa: u64 = 65535 & (src_nonpremul >> 48);
    const sr: u64 = 65535 & (src_nonpremul >> 32);
    const sg: u64 = 65535 & (src_nonpremul >> 16);
    const sb: u64 = 65535 & (src_nonpremul >> 0);
    dr = (dr *% da) / 65535;
    dg = (dg *% da) / 65535;
    db = (db *% da) / 65535;
    const ia: u64 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = ((sr *% sa) +% (dr *% ia)) / 65535;
    dg = ((sg *% sa) +% (dg *% ia)) / 65535;
    db = ((sb *% sa) +% (db *% ia)) / 65535;
    if (da != 0) {
        dr = (dr *% 65535) / da;
        dg = (dg *% 65535) / da;
        db = (db *% 65535) / da;
    }
    return (((db << 0) | (dg << 16)) | (dr << 32)) | (da << 48);
}

fn privCompositeNonpremulPremulU32Axxx(dst_nonpremul: u32, src_premul: u32) u32 {
    var da: u32 = 257 *% (255 & (dst_nonpremul >> 24));
    var dr: u32 = 257 *% (255 & (dst_nonpremul >> 16));
    var dg: u32 = 257 *% (255 & (dst_nonpremul >> 8));
    var db: u32 = 257 *% (255 & (dst_nonpremul >> 0));
    const sa: u32 = 257 *% (255 & (src_premul >> 24));
    const sr: u32 = 257 *% (255 & (src_premul >> 16));
    const sg: u32 = 257 *% (255 & (src_premul >> 8));
    const sb: u32 = 257 *% (255 & (src_premul >> 0));
    dr = (dr *% da) / 65535;
    dg = (dg *% da) / 65535;
    db = (db *% da) / 65535;
    const ia: u32 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = sr +% ((dr *% ia) / 65535);
    dg = sg +% ((dg *% ia) / 65535);
    db = sb +% ((db *% ia) / 65535);
    if (da != 0) {
        dr = (dr *% 65535) / da;
        dg = (dg *% 65535) / da;
        db = (db *% 65535) / da;
    }
    da >>= 8;
    dr >>= 8;
    dg >>= 8;
    db >>= 8;
    return (((db << 0) | (dg << 8)) | (dr << 16)) | (da << 24);
}

fn privCompositeNonpremulPremulU64Axxx(dst_nonpremul: u64, src_premul: u64) u64 {
    var da: u64 = 65535 & (dst_nonpremul >> 48);
    var dr: u64 = 65535 & (dst_nonpremul >> 32);
    var dg: u64 = 65535 & (dst_nonpremul >> 16);
    var db: u64 = 65535 & (dst_nonpremul >> 0);
    const sa: u64 = 65535 & (src_premul >> 48);
    const sr: u64 = 65535 & (src_premul >> 32);
    const sg: u64 = 65535 & (src_premul >> 16);
    const sb: u64 = 65535 & (src_premul >> 0);
    dr = (dr *% da) / 65535;
    dg = (dg *% da) / 65535;
    db = (db *% da) / 65535;
    const ia: u64 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = sr +% ((dr *% ia) / 65535);
    dg = sg +% ((dg *% ia) / 65535);
    db = sb +% ((db *% ia) / 65535);
    if (da != 0) {
        dr = (dr *% 65535) / da;
        dg = (dg *% 65535) / da;
        db = (db *% 65535) / da;
    }
    return (((db << 0) | (dg << 16)) | (dr << 32)) | (da << 48);
}

pub fn privCompositePremulNonpremulU32Axxx(dst_premul: u32, src_nonpremul: u32) u32 {
    var da: u32 = 257 *% (255 & (dst_premul >> 24));
    var dr: u32 = 257 *% (255 & (dst_premul >> 16));
    var dg: u32 = 257 *% (255 & (dst_premul >> 8));
    var db: u32 = 257 *% (255 & (dst_premul >> 0));
    const sa: u32 = 257 *% (255 & (src_nonpremul >> 24));
    const sr: u32 = 257 *% (255 & (src_nonpremul >> 16));
    const sg: u32 = 257 *% (255 & (src_nonpremul >> 8));
    const sb: u32 = 257 *% (255 & (src_nonpremul >> 0));
    const ia: u32 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = ((sr *% sa) +% (dr *% ia)) / 65535;
    dg = ((sg *% sa) +% (dg *% ia)) / 65535;
    db = ((sb *% sa) +% (db *% ia)) / 65535;
    da >>= 8;
    dr >>= 8;
    dg >>= 8;
    db >>= 8;
    return (((db << 0) | (dg << 8)) | (dr << 16)) | (da << 24);
}

pub fn privCompositePremulNonpremulU64Axxx(dst_premul: u64, src_nonpremul: u64) u64 {
    var da: u64 = 65535 & (dst_premul >> 48);
    var dr: u64 = 65535 & (dst_premul >> 32);
    var dg: u64 = 65535 & (dst_premul >> 16);
    var db: u64 = 65535 & (dst_premul >> 0);
    const sa: u64 = 65535 & (src_nonpremul >> 48);
    const sr: u64 = 65535 & (src_nonpremul >> 32);
    const sg: u64 = 65535 & (src_nonpremul >> 16);
    const sb: u64 = 65535 & (src_nonpremul >> 0);
    const ia: u64 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = ((sr *% sa) +% (dr *% ia)) / 65535;
    dg = ((sg *% sa) +% (dg *% ia)) / 65535;
    db = ((sb *% sa) +% (db *% ia)) / 65535;
    return (((db << 0) | (dg << 16)) | (dr << 32)) | (da << 48);
}

fn privCompositePremulPremulU32Axxx(dst_premul: u32, src_premul: u32) u32 {
    var da: u32 = 257 *% (255 & (dst_premul >> 24));
    var dr: u32 = 257 *% (255 & (dst_premul >> 16));
    var dg: u32 = 257 *% (255 & (dst_premul >> 8));
    var db: u32 = 257 *% (255 & (dst_premul >> 0));
    const sa: u32 = 257 *% (255 & (src_premul >> 24));
    const sr: u32 = 257 *% (255 & (src_premul >> 16));
    const sg: u32 = 257 *% (255 & (src_premul >> 8));
    const sb: u32 = 257 *% (255 & (src_premul >> 0));
    const ia: u32 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = sr +% ((dr *% ia) / 65535);
    dg = sg +% ((dg *% ia) / 65535);
    db = sb +% ((db *% ia) / 65535);
    da >>= 8;
    dr >>= 8;
    dg >>= 8;
    db >>= 8;
    return (((db << 0) | (dg << 8)) | (dr << 16)) | (da << 24);
}

fn privCompositePremulPremulU64Axxx(dst_premul: u64, src_premul: u64) u64 {
    var da: u64 = 65535 & (dst_premul >> 48);
    var dr: u64 = 65535 & (dst_premul >> 32);
    var dg: u64 = 65535 & (dst_premul >> 16);
    var db: u64 = 65535 & (dst_premul >> 0);
    const sa: u64 = 65535 & (src_premul >> 48);
    const sr: u64 = 65535 & (src_premul >> 32);
    const sg: u64 = 65535 & (src_premul >> 16);
    const sb: u64 = 65535 & (src_premul >> 0);
    const ia: u64 = 65535 -% sa;
    da = sa +% ((da *% ia) / 65535);
    dr = sr +% ((dr *% ia) / 65535);
    dg = sg +% ((dg *% ia) / 65535);
    db = sb +% ((db *% ia) / 65535);
    return (((db << 0) | (dg << 16)) | (dr << 32)) | (da << 48);
}

fn privSwizzleSquashAlign4Bgr5658888(dst_ptr: [*]u8, dst_len: usize, src_ptr: [*]const u8, src_len: usize, nonpremul: bool) u64 {
    const len: usize = (if (dst_len < src_len) dst_len else src_len) / 4;
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (true) {
        const previous_1 = n;
        n -%= 1;
        if (!(previous_1 != 0)) break;
        var argb: u32 = peekU32LE(s);
        if (nonpremul) {
            argb = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(argb);
        }
        const b5: u32 = 31 & (argb >> @intCast(8 - 5));
        const g6: u32 = 63 & (argb >> @intCast(16 - 6));
        const r5: u32 = 31 & (argb >> @intCast(24 - 5));
        const alpha: u32 = argb & 4278190080;
        pokeU32LE(d, ((alpha | (r5 << 11)) | (g6 << 5)) | (b5 << 0));
        s += 4;
        d += 4;
    }
    return len;
}

fn privSwizzleSquashAlign4Y8888(dst_ptr: [*]u8, dst_len: usize, src_ptr: [*]const u8, src_len: usize, nonpremul: bool) u64 {
    const len: usize = (if (dst_len < src_len) dst_len else src_len) / 4;
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (true) {
        const previous_1 = n;
        n -%= 1;
        if (!(previous_1 != 0)) break;
        var argb: u32 = peekU32LE(s);
        if (nonpremul) {
            argb = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(argb);
        }
        const s0: u32 = @as(u32, color.colorU32ArgbPremulAsColorU8Gray(argb));
        pokeU32LE(d, (argb & 4278190080) | (s0 *% 65793));
        s += 4;
        d += 4;
    }
    return len;
}

fn privSwizzleSwapRgbBgr(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const len: usize = (if (dst_len < src_len) dst_len else src_len) / 3;
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (true) {
        const previous_1 = n;
        n -%= 1;
        if (!(previous_1 != 0)) break;
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s2;
        d[1] = s1;
        d[2] = s0;
        s += 3;
        d += 3;
    }
    return len;
}

fn privSwizzleSwapRgbxBgrx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const pixels = @min(dst_len, src_len) / 4;
    // Load before storing so in-place RGBA <-> BGRA also works. Rows can
    // start at any alignment, and the last 1..3 pixels stay scalar.
    var i: usize = 0;
    while (i + 4 <= pixels) : (i += 4) {
        const rgba: @Vector(16, u8) = src_ptr[4 * i ..][0..16].*;
        dst_ptr[4 * i ..][0..16].* = @shuffle(u8, rgba, undefined, @Vector(16, i32){
            2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15,
        });
    }
    while (i < pixels) : (i += 1) {
        const p = src_ptr[4 * i ..][0..4].*;
        dst_ptr[4 * i ..][0..4].* = .{ p[2], p[1], p[0], p[3] };
    }
    return pixels;
}

fn privSwizzleSwapRgbxBgrx64(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const len: usize = (if (dst_len < src_len) dst_len else src_len) / 8;
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (true) {
        const previous_1 = n;
        n -%= 1;
        if (!(previous_1 != 0)) break;
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        const s3: u8 = s[3];
        const s4: u8 = s[4];
        const s5: u8 = s[5];
        const s6: u8 = s[6];
        const s7: u8 = s[7];
        d[0] = s4;
        d[1] = s5;
        d[2] = s2;
        d[3] = s3;
        d[4] = s0;
        d[5] = s1;
        d[6] = s6;
        d[7] = s7;
        s += 8;
        d += 8;
    }
    return len;
}

fn privSwizzleCopy11(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const len: usize = (if (dst_len < src_len) dst_len else src_len);
    if (len > 0) {
        @memmove(dst_ptr[0..len], src_ptr[0..len]);
    }
    return len;
}

fn privSwizzleCopy22(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    if (len > 0) {
        @memmove(dst_ptr[0..(len *% 2)], src_ptr[0..(len *% 2)]);
    }
    return len;
}

fn privSwizzleCopy33(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len3 < src_len3) dst_len3 else src_len3);
    if (len > 0) {
        @memmove(dst_ptr[0..(len *% 3)], src_ptr[0..(len *% 3)]);
    }
    return len;
}

fn privSwizzleCopy44(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    if (len > 0) {
        @memmove(dst_ptr[0..(len *% 4)], src_ptr[0..(len *% 4)]);
    }
    return len;
}

fn privSwizzleCopy88(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len8 < src_len8) dst_len8 else src_len8);
    if (len > 0) {
        @memmove(dst_ptr[0..(len *% 8)], src_ptr[0..(len *% 8)]);
    }
    return len;
}

fn privSwizzleBgr565Bgr(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len2 < src_len3) dst_len2 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const b5: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 3));
        const g6: u32 = @as(u32, @bitCast(@as(i32, s[1]) >> 2));
        const r5: u32 = @as(u32, @bitCast(@as(i32, s[2]) >> 3));
        const rgb_565: u32 = ((r5 << 11) | (g6 << 5)) | (b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565Bgrx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const b5: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 3));
        const g6: u32 = @as(u32, @bitCast(@as(i32, s[1]) >> 2));
        const r5: u32 = @as(u32, @bitCast(@as(i32, s[2]) >> 3));
        const rgb_565: u32 = ((r5 << 11) | (g6 << 5)) | (b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4)))));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len2 < src_len8) dst_len2 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorU64ArgbNonpremulAsColorU32ArgbPremul(peekU64LE(ptrAddSigned(s, 0 * 8)))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sr: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sb: u32 = 257 *% (@as(u32, s[0]));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len2 < src_len8) dst_len2 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(peekU32LE(ptrAddSigned(s, 0 * 4))));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len2 < src_len8) dst_len2 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorU64AsColorU32(peekU64LE(ptrAddSigned(s, 0 * 8)))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sr: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sb: u32 = 257 *% (@as(u32, s[0]));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565BgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len2 < src_len8) dst_len2 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565Rgb(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len2 < src_len3) dst_len2 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const r5: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 3));
        const g6: u32 = @as(u32, @bitCast(@as(i32, s[1]) >> 2));
        const b5: u32 = @as(u32, @bitCast(@as(i32, s[2]) >> 3));
        const rgb_565: u32 = ((r5 << 11) | (g6 << 5)) | (b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565RgbaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4))))));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565RgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sb: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sr: u32 = 257 *% (@as(u32, s[0]));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565RgbaPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)))));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565RgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len2 < src_len4) dst_len2 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sb: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sr: u32 = 257 *% (@as(u32, s[0]));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565Y(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const len: usize = (if (dst_len2 < src_len) dst_len2 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const y5: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 3));
        const y6: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 2));
        const rgb_565: u32 = ((y5 << 11) | (y6 << 5)) | (y5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565Y16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const y5: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 3));
        const y6: u32 = @as(u32, @bitCast(@as(i32, s[0]) >> 2));
        const rgb_565: u32 = ((y5 << 11) | (y6 << 5)) | (y5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565Y16le(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const y5: u32 = @as(u32, @bitCast(@as(i32, s[1]) >> 3));
        const y6: u32 = @as(u32, @bitCast(@as(i32, s[1]) >> 2));
        const rgb_565: u32 = ((y5 << 11) | (y6 << 5)) | (y5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(rgb_565)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565YaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565YaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const sa: u32 = 257 *% (@as(u32, s[1]));
        const sy: u32 = 257 *% (@as(u32, s[0]));
        const old_rgb_565: u32 = @as(u32, peekU16LE(ptrAddSigned(d, 0 * 2)));
        const old_r5: u32 = 31 & (old_rgb_565 >> 11);
        var dr: u32 = (33825 *% old_r5) >> 4;
        const old_g6: u32 = 63 & (old_rgb_565 >> 5);
        var dg: u32 = (4161 *% old_g6) >> 2;
        const old_b5: u32 = 31 & (old_rgb_565 >> 0);
        var db: u32 = (33825 *% old_b5) >> 4;
        const ia: u32 = 65535 -% sa;
        dr = ((sy *% sa) +% (dr *% ia)) / 65535;
        dg = ((sy *% sa) +% (dg *% ia)) / 65535;
        db = ((sy *% sa) +% (db *% ia)) / 65535;
        const new_r5: u32 = 31 & (dr >> 11);
        const new_g6: u32 = 63 & (dg >> 10);
        const new_b5: u32 = 31 & (db >> 11);
        const new_rgb_565: u32 = ((new_r5 << 11) | (new_g6 << 5)) | (new_b5 << 0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(new_rgb_565)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565IndexSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len2: usize = dst_len / 2;
    const len: usize = (if (dst_len2 < src_len) dst_len2 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    const loop_unroll_count: usize = 4;
    while (n >= loop_unroll_count) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), peekU16LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        pokeU16LE(ptrAddSigned(d, 1 * 2), peekU16LE(dst_palette_ptr + (@as(usize, @intCast(s[1])) *% 4)));
        pokeU16LE(ptrAddSigned(d, 2 * 2), peekU16LE(dst_palette_ptr + (@as(usize, @intCast(s[2])) *% 4)));
        pokeU16LE(ptrAddSigned(d, 3 * 2), peekU16LE(dst_palette_ptr + (@as(usize, @intCast(s[3])) *% 4)));
        s += loop_unroll_count *% 1;
        d += loop_unroll_count *% 2;
        n -%= loop_unroll_count;
    }
    while (n >= 1) {
        pokeU16LE(ptrAddSigned(d, 0 * 2), peekU16LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565IndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len2: usize = dst_len / 2;
    const len: usize = (if (dst_len2 < src_len) dst_len2 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(d, 0 * 2)));
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        pokeU16LE(ptrAddSigned(d, 0 * 2), color.colorU32ArgbPremulAsColorU16Rgb565(privCompositePremulNonpremulU32Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgr565IndexBinaryAlphaSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len2: usize = dst_len / 2;
    const len: usize = (if (dst_len2 < src_len) dst_len2 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0 != 0) {
            pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(s0)));
        }
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2)));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU64ArgbNonpremulAsColorU32ArgbPremul(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sr: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sb: u32 = 257 *% (@as(u32, s[0]));
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s0;
        d[1] = s1;
        d[2] = s2;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU64AsColorU32(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sr: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sb: u32 = 257 *% (@as(u32, s[0]));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4))));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(color.colorU64ArgbNonpremulAsColorU32ArgbPremul(peekU64LE(ptrAddSigned(s, 0 * 8))));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sb: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sr: u32 = 257 *% (@as(u32, s[0]));
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sb: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sr: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s2;
        d[1] = s1;
        d[2] = s0;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(color.colorU64AsColorU32(peekU64LE(ptrAddSigned(s, 0 * 8))));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sb: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sr: u32 = 257 *% (@as(u32, s[0]));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbaPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len3 < src_len8) dst_len3 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[2]));
        var dg: u32 = 257 *% (@as(u32, d[1]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sb: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sr: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        d[0] = @as(u8, @truncate(db >> 8));
        d[1] = @as(u8, @truncate(dg >> 8));
        d[2] = @as(u8, @truncate(dr >> 8));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrRgbx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const b0: u8 = s[0];
        const b1: u8 = s[1];
        const b2: u8 = s[2];
        d[0] = b2;
        d[1] = b1;
        d[2] = b0;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(peekU64LE(ptrAddSigned(s, 0 * 8))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositeNonpremulNonpremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU32ArgbPremulAsColorU32ArgbNonpremul(s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulPremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(color.colorU64ArgbPremulAsColorU64ArgbNonpremul(peekU64LE(ptrAddSigned(s, 0 * 8)))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositeNonpremulPremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulIndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len4: usize = dst_len / 4;
    const len: usize = (if (dst_len4 < src_len) dst_len4 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulRgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulRgbaPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU32ArgbPremulAsColorU32ArgbNonpremul(s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulRgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulPremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulYaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU32LE(ptrAddSigned(d, 0 * 4), s0);
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremulYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositeNonpremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        const s3: u8 = s[3];
        d[0] = s0;
        d[1] = s0;
        d[2] = s1;
        d[3] = s1;
        d[4] = s2;
        d[5] = s2;
        d[6] = s3;
        d[7] = s3;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulNonpremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len8 < src_len8) dst_len8 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulNonpremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = color.colorU32AsColorU64(color.colorU32ArgbPremulAsColorU32ArgbNonpremul(peekU32LE(ptrAddSigned(s, 0 * 4))));
        pokeU64LE(ptrAddSigned(d, 0 * 8), s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulPremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len8 < src_len8) dst_len8 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU64LE(ptrAddSigned(d, 0 * 8), color.colorU64ArgbPremulAsColorU64ArgbNonpremul(s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len8 < src_len8) dst_len8 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulPremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leIndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len8: usize = dst_len / 8;
    const len: usize = (if (dst_len8 < src_len) dst_len8 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = color.colorU32AsColorU64(peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulNonpremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leRgbaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        const s3: u8 = s[3];
        d[0] = s2;
        d[1] = s2;
        d[2] = s1;
        d[3] = s1;
        d[4] = s0;
        d[5] = s0;
        d[6] = s3;
        d[7] = s3;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leRgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = color.colorU32AsColorU64(color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4))));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulNonpremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leRgbaPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = color.colorU32AsColorU64(color.colorU32ArgbPremulAsColorU32ArgbNonpremul(color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)))));
        pokeU64LE(ptrAddSigned(d, 0 * 8), s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leRgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = color.colorU32AsColorU64(color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4))));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulPremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leYaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len8 < src_len2) dst_len8 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = (@as(u64, s[1]) *% 72339069014638592) | (@as(u64, s[0]) *% 1103823438081);
        pokeU64LE(ptrAddSigned(d, 0 * 8), s0);
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraNonpremul4x16leYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len8 < src_len2) dst_len8 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = (@as(u64, s[1]) *% 72339069014638592) | (@as(u64, s[0]) *% 1103823438081);
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositeNonpremulNonpremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64ArgbNonpremulAsColorU32ArgbPremul(s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositePremulNonpremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulPremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositePremulPremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulIndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len4: usize = dst_len / 4;
    const len: usize = (if (dst_len4 < src_len) dst_len4 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorSwapU32ArgbAbgr(color.colorU64ArgbNonpremulAsColorU32ArgbPremul(s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = color.colorSwapU64ArgbAbgr(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositePremulNonpremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulPremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorSwapU32ArgbAbgr(color.colorU64AsColorU32(s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulRgbaPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = color.colorSwapU64ArgbAbgr(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositePremulPremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulYaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremulYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU32LE(ptrAddSigned(d, 0 * 4));
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU32LE(ptrAddSigned(d, 0 * 4), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgraPremul4x16leBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len8 < src_len8) dst_len8 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = peekU64LE(ptrAddSigned(d, 0 * 8));
        const s0: u64 = peekU64LE(ptrAddSigned(s, 0 * 8));
        pokeU64LE(ptrAddSigned(d, 0 * 8), privCompositePremulPremulU64Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrwBgr(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len4 < src_len3) dst_len4 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), 4278190080 | peekU24LE(ptrAddSigned(s, 0 * 3)));
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrwBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2))));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrwBgrx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), 4278190080 | peekU32LE(ptrAddSigned(s, 0 * 4)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrwRgb(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len4 < src_len3) dst_len4 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const b0: u8 = s[0];
        const b1: u8 = s[1];
        const b2: u8 = s[2];
        d[0] = b2;
        d[1] = b1;
        d[2] = b0;
        d[3] = 255;
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrwRgbx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len4 < src_len4) dst_len4 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const b0: u8 = s[0];
        const b1: u8 = s[1];
        const b2: u8 = s[2];
        d[0] = b2;
        d[1] = b1;
        d[2] = b0;
        d[3] = 255;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrw4x16leBgr(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len8 < src_len3) dst_len8 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s0;
        d[1] = s0;
        d[2] = s1;
        d[3] = s1;
        d[4] = s2;
        d[5] = s2;
        d[6] = 255;
        d[7] = 255;
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrw4x16leBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len8 < src_len2) dst_len8 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU64LE(ptrAddSigned(d, 0 * 8), color.colorU32AsColorU64(color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2)))));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrw4x16leBgrx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len8 < src_len4) dst_len8 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s0;
        d[1] = s0;
        d[2] = s1;
        d[3] = s1;
        d[4] = s2;
        d[5] = s2;
        d[6] = 255;
        d[7] = 255;
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleBgrw4x16leRgb(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len8 < src_len3) dst_len8 else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        const s2: u8 = s[2];
        d[0] = s2;
        d[1] = s2;
        d[2] = s1;
        d[3] = s1;
        d[4] = s0;
        d[5] = s0;
        d[6] = 255;
        d[7] = 255;
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU24LE(ptrAddSigned(d, 0 * 3), color.colorSwapU32ArgbAbgr(color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2)))));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbaNonpremulBgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), privColorU64AsColorU32SwapU32ArgbAbgr(peekU64LE(ptrAddSigned(s, 0 * 8))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbaNonpremulBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = color.colorSwapU64ArgbAbgr(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositeNonpremulNonpremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbaNonpremulBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), privColorU64AsColorU32SwapU32ArgbAbgr(color.colorU64ArgbPremulAsColorU64ArgbNonpremul(peekU64LE(ptrAddSigned(s, 0 * 8)))));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbaNonpremulBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len4 < src_len8) dst_len4 else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u64 = color.colorU32AsColorU64(peekU32LE(ptrAddSigned(d, 0 * 4)));
        const s0: u64 = color.colorSwapU64ArgbAbgr(peekU64LE(ptrAddSigned(s, 0 * 8)));
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorU64AsColorU32(privCompositeNonpremulPremulU64Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleRgbwBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), color.colorSwapU32ArgbAbgr(color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2)))));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxIndexSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len3: usize = dst_len / 3;
    const len: usize = (if (dst_len3 < src_len) dst_len3 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    const loop_unroll_count: usize = 4;
    while (n > loop_unroll_count) {
        pokeU32LE(ptrAddSigned(d, 0 * 3), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 1 * 3), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[1])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 2 * 3), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[2])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 3 * 3), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[3])) *% 4)));
        s += loop_unroll_count *% 1;
        d += loop_unroll_count *% 3;
        n -%= loop_unroll_count;
    }
    while (n >= 1) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxIndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len3: usize = dst_len / 3;
    const len: usize = (if (dst_len3 < src_len) dst_len3 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU24LE(ptrAddSigned(d, 0 * 3)) | 4278190080;
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        pokeU24LE(ptrAddSigned(d, 0 * 3), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxIndexBinaryAlphaSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len3: usize = dst_len / 3;
    const len: usize = (if (dst_len3 < src_len) dst_len3 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    const loop_unroll_count: usize = 4;
    while (n >= loop_unroll_count) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0 != 0) {
            pokeU24LE(ptrAddSigned(d, 0 * 3), s0);
        }
        const s1: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[1])) *% 4));
        if (s1 != 0) {
            pokeU24LE(ptrAddSigned(d, 1 * 3), s1);
        }
        const s2: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[2])) *% 4));
        if (s2 != 0) {
            pokeU24LE(ptrAddSigned(d, 2 * 3), s2);
        }
        const s3: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[3])) *% 4));
        if (s3 != 0) {
            pokeU24LE(ptrAddSigned(d, 3 * 3), s3);
        }
        s += loop_unroll_count *% 1;
        d += loop_unroll_count *% 3;
        n -%= loop_unroll_count;
    }
    while (n >= 1) {
        const s0_1: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0_1 != 0) {
            pokeU24LE(ptrAddSigned(d, 0 * 3), s0_1);
        }
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxXxxx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len3 < src_len4) dst_len3 else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU24LE(ptrAddSigned(d, 0 * 3), peekU32LE(ptrAddSigned(s, 0 * 4)));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxY(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const len: usize = (if (dst_len3 < src_len) dst_len3 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        d[0] = s0;
        d[1] = s0;
        d[2] = s0;
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxY16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        d[0] = s0;
        d[1] = s0;
        d[2] = s0;
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxY16le(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[1];
        d[0] = s0;
        d[1] = s0;
        d[2] = s0;
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxYaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU24LE(ptrAddSigned(d, 0 * 3), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len3: usize = dst_len / 3;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len3 < src_len2) dst_len3 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = peekU24LE(ptrAddSigned(d, 0 * 3)) | 4278190080;
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        pokeU24LE(ptrAddSigned(d, 0 * 3), privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 3);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxIndexSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len4: usize = dst_len / 4;
    const len: usize = (if (dst_len4 < src_len) dst_len4 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    const loop_unroll_count: usize = 4;
    while (n >= loop_unroll_count) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 1 * 4), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[1])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 2 * 4), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[2])) *% 4)));
        pokeU32LE(ptrAddSigned(d, 3 * 4), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[3])) *% 4)));
        s += loop_unroll_count *% 1;
        d += loop_unroll_count *% 4;
        n -%= loop_unroll_count;
    }
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4)));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxIndexBinaryAlphaSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len4: usize = dst_len / 4;
    const len: usize = (if (dst_len4 < src_len) dst_len4 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    const loop_unroll_count: usize = 4;
    while (n >= loop_unroll_count) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0 != 0) {
            pokeU32LE(ptrAddSigned(d, 0 * 4), s0);
        }
        const s1: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[1])) *% 4));
        if (s1 != 0) {
            pokeU32LE(ptrAddSigned(d, 1 * 4), s1);
        }
        const s2: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[2])) *% 4));
        if (s2 != 0) {
            pokeU32LE(ptrAddSigned(d, 2 * 4), s2);
        }
        const s3: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[3])) *% 4));
        if (s3 != 0) {
            pokeU32LE(ptrAddSigned(d, 3 * 4), s3);
        }
        s += loop_unroll_count *% 1;
        d += loop_unroll_count *% 4;
        n -%= loop_unroll_count;
    }
    while (n >= 1) {
        const s0_1: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0_1 != 0) {
            pokeU32LE(ptrAddSigned(d, 0 * 4), s0_1);
        }
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxY(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const len: usize = (if (dst_len4 < src_len) dst_len4 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), 4278190080 | (65793 *% @as(u32, s[0])));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxY16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), 4278190080 | (65793 *% @as(u32, s[0])));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxY16le(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len4: usize = dst_len / 4;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len4 < src_len2) dst_len4 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU32LE(ptrAddSigned(d, 0 * 4), 4278190080 | (65793 *% @as(u32, s[1])));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 4);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxxxxxIndexSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len8: usize = dst_len / 8;
    const len: usize = (if (dst_len8 < src_len) dst_len8 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU64LE(ptrAddSigned(d, 0 * 8), color.colorU32AsColorU64(peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4))));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxxxxxIndexBinaryAlphaSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const dst_len8: usize = dst_len / 8;
    const len: usize = (if (dst_len8 < src_len) dst_len8 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0 != 0) {
            pokeU64LE(ptrAddSigned(d, 0 * 8), color.colorU32AsColorU64(s0));
        }
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxxxxxY(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const len: usize = (if (dst_len8 < src_len) dst_len8 else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        pokeU64LE(ptrAddSigned(d, 0 * 8), 18446462598732840960 | (1103823438081 *% @as(u64, s[0])));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxxxxxY16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len8 < src_len2) dst_len8 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = @as(u64, peekU16BE(ptrAddSigned(s, 0 * 2)));
        pokeU64LE(ptrAddSigned(d, 0 * 8), 18446462598732840960 | (4295032833 *% s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleXxxxxxxxY16le(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len8: usize = dst_len / 8;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len8 < src_len2) dst_len8 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u64 = @as(u64, peekU16LE(ptrAddSigned(s, 0 * 2)));
        pokeU64LE(ptrAddSigned(d, 0 * 8), 18446462598732840960 | (4295032833 *% s0));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 8);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgr(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len < src_len3) dst_len else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = 4278190080 | peekU24LE(ptrAddSigned(s, 0 * 3));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgr565(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len < src_len2) dst_len else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptrAddSigned(s, 0 * 2)));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4)));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = 4278190080 | (65793 *% (@as(u32, d[0])));
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraNonpremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len < src_len8) dst_len else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        d[0] = color.colorU64ArgbNonpremulAsColorU8Gray(peekU64LE(ptrAddSigned(s, 0 * 8)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraNonpremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len < src_len8) dst_len else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[0]));
        var dg: u32 = 257 *% (@as(u32, d[0]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = ((sr *% sa) +% (dr *% ia)) / 65535;
        dg = ((sg *% sa) +% (dg *% ia)) / 65535;
        db = ((sb *% sa) +% (db *% ia)) / 65535;
        const weighted_average: u32 = (((19595 *% dr) +% (38470 *% dg)) +% (7471 *% db)) +% 32768;
        d[0] = @as(u8, @truncate(weighted_average >> 24));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(ptrAddSigned(s, 0 * 4));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[0]));
        var dg: u32 = 257 *% (@as(u32, d[0]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = 257 *% (@as(u32, s[3]));
        const sr: u32 = 257 *% (@as(u32, s[2]));
        const sg: u32 = 257 *% (@as(u32, s[1]));
        const sb: u32 = 257 *% (@as(u32, s[0]));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        const weighted_average: u32 = (((19595 *% dr) +% (38470 *% dg)) +% (7471 *% db)) +% 32768;
        d[0] = @as(u8, @truncate(weighted_average >> 24));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraPremul4x16leSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len < src_len8) dst_len else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        d[0] = color.colorU64ArgbPremulAsColorU8Gray(peekU64LE(ptrAddSigned(s, 0 * 8)));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgraPremul4x16leSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len8: usize = src_len / 8;
    const len: usize = (if (dst_len < src_len8) dst_len else src_len8);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        var dr: u32 = 257 *% (@as(u32, d[0]));
        var dg: u32 = 257 *% (@as(u32, d[0]));
        var db: u32 = 257 *% (@as(u32, d[0]));
        const sa: u32 = @as(u32, peekU16LE(s + 6));
        const sr: u32 = @as(u32, peekU16LE(s + 4));
        const sg: u32 = @as(u32, peekU16LE(s + 2));
        const sb: u32 = @as(u32, peekU16LE(s + 0));
        const ia: u32 = 65535 -% sa;
        dr = sr +% ((dr *% ia) / 65535);
        dg = sg +% ((dg *% ia) / 65535);
        db = sb +% ((db *% ia) / 65535);
        const weighted_average: u32 = (((19595 *% dr) +% (38470 *% dg)) +% (7471 *% db)) +% 32768;
        d[0] = @as(u8, @truncate(weighted_average >> 24));
        s = ptrAddSigned(s, 1 * 8);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYBgrx(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = 4278190080 | peekU32LE(ptrAddSigned(s, 0 * 4));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYRgb(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len3: usize = src_len / 3;
    const len: usize = (if (dst_len < src_len3) dst_len else src_len3);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = 4278190080 | peekU24BE(ptrAddSigned(s, 0 * 3));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 3);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYRgbaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(ptrAddSigned(s, 0 * 4))));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYRgbaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = 4278190080 | (65793 *% (@as(u32, d[0])));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYRgbaPremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(s0);
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYRgbaPremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len4: usize = src_len / 4;
    const len: usize = (if (dst_len < src_len4) dst_len else src_len4);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = 4278190080 | (65793 *% (@as(u32, d[0])));
        const s0: u32 = color.colorSwapU32ArgbAbgr(peekU32LE(ptrAddSigned(s, 0 * 4)));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(privCompositePremulPremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 4);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYY16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len < src_len2) dst_len else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        d[0] = s[0];
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYY16le(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len < src_len2) dst_len else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        d[0] = s[1];
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYYaNonpremulSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len < src_len2) dst_len else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        d[0] = @as(u8, @truncate(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(s0)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len < src_len2) dst_len else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = 4278190080 | (@as(u32, d[0]) *% 65793);
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        d[0] = @as(u8, @truncate(privCompositePremulNonpremulU32Axxx(d0, s0)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYIndexSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const len: usize = (if (dst_len < src_len) dst_len else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        d[0] = dst_palette_ptr[@as(usize, @intCast(s[0])) *% 4];
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYIndexBgraNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const len: usize = (if (dst_len < src_len) dst_len else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = 4278190080 | (65793 *% (@as(u32, d[0])));
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        d[0] = color.colorU32ArgbPremulAsColorU8Gray(privCompositePremulNonpremulU32Axxx(d0, s0));
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYIndexBinaryAlphaSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    if (dst_palette_len != 1024) {
        return 0;
    }
    const len: usize = (if (dst_len < src_len) dst_len else src_len);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u32 = peekU32LE(dst_palette_ptr + (@as(usize, @intCast(s[0])) *% 4));
        if (s0 != 0) {
            d[0] = @as(u8, @truncate(s0));
        }
        s = ptrAddSigned(s, 1 * 1);
        d = ptrAddSigned(d, 1 * 1);
        n -%= 1;
    }
    return len;
}

fn privSwizzleY16leY16be(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const s0: u8 = s[0];
        const s1: u8 = s[1];
        d[0] = s1;
        d[1] = s0;
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

fn privSwizzleYaNonpremulYaNonpremulSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, src_ptr: [*]const u8, src_len: usize) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    const dst_len2: usize = dst_len / 2;
    const src_len2: usize = src_len / 2;
    const len: usize = (if (dst_len2 < src_len2) dst_len2 else src_len2);
    var d: [*]u8 = dst_ptr;
    var s: [*]const u8 = src_ptr;
    var n: usize = len;
    while (n >= 1) {
        const d0: u32 = (@as(u32, d[1]) << 24) | (@as(u32, d[0]) *% 65793);
        const s0: u32 = (@as(u32, s[1]) << 24) | (@as(u32, s[0]) *% 65793);
        const c0: u32 = privCompositeNonpremulNonpremulU32Axxx(d0, s0);
        pokeU16LE(ptrAddSigned(d, 0 * 2), @as(u16, @truncate(c0 >> 16)));
        s = ptrAddSigned(s, 1 * 2);
        d = ptrAddSigned(d, 1 * 2);
        n -%= 1;
    }
    return len;
}

pub fn privSwizzleTransparentBlackSrc(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, num_pixels: u64, dst_pixfmt_bytes_per_pixel: u32) u64 {
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    var n: u64 = dst_len / @as(u64, dst_pixfmt_bytes_per_pixel);
    if (n > num_pixels) {
        n = num_pixels;
    }
    @memset(dst_ptr[0..@intCast(n * dst_pixfmt_bytes_per_pixel)], 0);
    return n;
}

pub fn privSwizzleTransparentBlackSrcOver(dst_ptr: [*]u8, dst_len: usize, dst_palette_ptr: [*]u8, dst_palette_len: usize, num_pixels: u64, dst_pixfmt_bytes_per_pixel: u32) u64 {
    _ = dst_ptr;
    _ = dst_palette_ptr;
    _ = dst_palette_len;
    var n: u64 = dst_len / @as(u64, dst_pixfmt_bytes_per_pixel);
    if (n > num_pixels) {
        n = num_pixels;
    }
    return n;
}

pub fn privPixelSwizzlerPrepareY(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleCopy11;
        },
        2147485029 => {
            return privSwizzleBgr565Y;
        },
        2147485832, 2684356744 => {
            return privSwizzleXxxY;
        },
        2164295816, 2181073032, 2197850248, 2415954056, 2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleXxxxY;
        },
        2164308923, 2181086139, 2701179835, 2717957051 => {
            return privSwizzleXxxxxxxxY;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareY16be(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYY16be;
        },
        536870923 => {
            return privSwizzleY16leY16be;
        },
        537919499 => {
            return privSwizzleCopy22;
        },
        2147485029 => {
            return privSwizzleBgr565Y16be;
        },
        2147485832, 2684356744 => {
            return privSwizzleXxxY16be;
        },
        2164295816, 2181073032, 2197850248, 2415954056, 2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleXxxxY16be;
        },
        2164308923, 2181086139, 2701179835, 2717957051 => {
            return privSwizzleXxxxxxxxY16be;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareY16le(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYY16le;
        },
        536870923 => {
            return privSwizzleCopy22;
        },
        537919499 => {
            return privSwizzleY16leY16be;
        },
        2147485029 => {
            return privSwizzleBgr565Y16le;
        },
        2147485832, 2684356744 => {
            return privSwizzleXxxY16le;
        },
        2164295816, 2181073032, 2197850248, 2415954056, 2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleXxxxY16le;
        },
        2164308923, 2181086139, 2701179835, 2717957051 => {
            return privSwizzleXxxxxxxxY16le;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareYaNonpremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYYaNonpremulSrc;
                },
                1 => {
                    return privSwizzleYYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        553648264 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy22;
                },
                1 => {
                    return privSwizzleYaNonpremulYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565YaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgr565YaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832, 2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxYaNonpremulSrc;
                },
                1 => {
                    return privSwizzleXxxYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816, 2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulYaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032, 2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulYaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraPremulYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923, 2701179835 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leYaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leYaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareIndexedBgraNonpremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleSquashAlign4Y8888(dst_palette.ptr, dst_palette.len, src_palette.ptr, src_palette.len, true) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleYIndexSrc;
                },
                1 => {
                    if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                        return null;
                    }
                    return privSwizzleYIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164523016 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy11;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleSquashAlign4Bgr5658888(dst_palette.ptr, dst_palette.len, src_palette.ptr, src_palette.len, true) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleBgr565IndexSrc;
                },
                1 => {
                    if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                        return null;
                    }
                    return privSwizzleBgr565IndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleBgraPremulBgraNonpremulSrc(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleXxxIndexSrc;
                },
                1 => {
                    if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                        return null;
                    }
                    return privSwizzleXxxIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxxxxxIndexSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleBgraPremulBgraNonpremulSrc(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                        return null;
                    }
                    return privSwizzleBgraPremulIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleBgraPremulRgbaNonpremulSrc(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleXxxIndexSrc;
                },
                1 => {
                    if (privSwizzleSwapRgbxBgrx(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleXxxIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            if (privSwizzleSwapRgbxBgrx(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    if (privSwizzleBgraPremulRgbaNonpremulSrc(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    if (privSwizzleSwapRgbxBgrx(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                        return null;
                    }
                    return privSwizzleBgraPremulIndexBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2952824968 => {},
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareIndexedBgraBinary(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    switch (dst_pixfmt.repr) {
        536870920 => {
            if (privSwizzleSquashAlign4Y8888(dst_palette.ptr, dst_palette.len, src_palette.ptr, src_palette.len, false) != @as(u64, @divTrunc(1024, 4))) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYIndexSrc;
                },
                1 => {
                    return privSwizzleYIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164523016, 2181300232, 2198077448 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy11;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            if (privSwizzleSquashAlign4Bgr5658888(dst_palette.ptr, dst_palette.len, src_palette.ptr, src_palette.len, false) != @as(u64, @divTrunc(1024, 4))) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565IndexSrc;
                },
                1 => {
                    return privSwizzleBgr565IndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxIndexSrc;
                },
                1 => {
                    return privSwizzleXxxIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816, 2181073032, 2197850248 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    return privSwizzleXxxxIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923, 2181086139 => {
            if (privSliceU8CopyFromSlice(dst_palette, src_palette) != 1024) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxxxxxIndexSrc;
                },
                1 => {
                    return privSwizzleXxxxxxxxIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2684356744 => {
            if (privSwizzleSwapRgbxBgrx(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxIndexSrc;
                },
                1 => {
                    return privSwizzleXxxIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728, 2717943944, 2734721160 => {
            if (privSwizzleSwapRgbxBgrx(dst_palette.ptr, dst_palette.len, emptyMutPtr(u8), 0, src_palette.ptr, src_palette.len) != @as(u64, @divTrunc(1024, 4))) {
                return null;
            }
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleXxxxIndexSrc;
                },
                1 => {
                    return privSwizzleXxxxIndexBinaryAlphaSrcOver;
                },
                else => {},
            }
            return null;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgr565(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYBgr565;
        },
        2147485029 => {
            return privSwizzleCopy22;
        },
        2147485832 => {
            return privSwizzleBgrBgr565;
        },
        2164295816, 2181073032, 2197850248, 2415954056 => {
            return privSwizzleBgrwBgr565;
        },
        2164308923, 2181086139 => {
            return privSwizzleBgrw4x16leBgr565;
        },
        2684356744 => {
            return privSwizzleRgbBgr565;
        },
        2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleRgbwBgr565;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgr(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYBgr;
        },
        2147485029 => {
            return privSwizzleBgr565Bgr;
        },
        2147485832 => {
            return privSwizzleCopy33;
        },
        2164295816, 2181073032, 2197850248, 2415954056 => {
            return privSwizzleBgrwBgr;
        },
        2164308923, 2181086139 => {
            return privSwizzleBgrw4x16leBgr;
        },
        2684356744 => {
            return privSwizzleSwapRgbBgr;
        },
        2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleBgrwRgb;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgraNonpremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleYBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565BgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgr565BgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgrBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraPremulBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2197850248, 2415954056 => {},
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraNonpremulRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2734721160, 2952824968 => {},
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgraNonpremul4x16le(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYBgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleYBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565BgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgr565BgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgrBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulBgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy88;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulBgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraPremulBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2197850248, 2415954056 => {},
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleRgbaNonpremulBgraNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleRgbaNonpremulBgraNonpremul4x16leSrcOver;
                },
                else => {},
            }
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulRgbaNonpremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaNonpremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2734721160, 2952824968 => {},
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgraPremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYBgraPremulSrc;
                },
                1 => {
                    return privSwizzleYBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565BgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgr565BgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgrBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraPremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgraPremul4x16le(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleYBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565BgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgr565BgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgrBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraPremulBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181086139 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy88;
                },
                1 => {
                    return privSwizzleBgraPremul4x16leBgraPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2197850248, 2415954056 => {},
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleRgbaNonpremulBgraPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleRgbaNonpremulBgraPremul4x16leSrcOver;
                },
                else => {},
            }
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulRgbaPremul4x16leSrc;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaPremul4x16leSrcOver;
                },
                else => {},
            }
            return null;
        },
        2734721160, 2952824968 => {},
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgraBinary(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYBgraPremulSrc;
                },
                1 => {
                    return privSwizzleYBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565BgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgr565BgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgrBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032, 2197850248 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraPremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraNonpremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareBgrx(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYBgrx;
        },
        2147485029 => {
            return privSwizzleBgr565Bgrx;
        },
        2147485832 => {
            return privSwizzleXxxXxxx;
        },
        2164295816, 2181073032, 2197850248 => {
            return privSwizzleBgrwBgrx;
        },
        2164308923 => {
            return privSwizzleBgrw4x16leBgrx;
        },
        2415954056 => {
            return privSwizzleCopy44;
        },
        2684356744 => {
            return privSwizzleBgrRgbx;
        },
        2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleBgrwRgbx;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareRgb(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    _ = blend;
    switch (dst_pixfmt.repr) {
        536870920 => {
            return privSwizzleYRgb;
        },
        2147485029 => {
            return privSwizzleBgr565Rgb;
        },
        2147485832 => {
            return privSwizzleSwapRgbBgr;
        },
        2164295816, 2181073032, 2197850248, 2415954056 => {
            return privSwizzleBgrwRgb;
        },
        2164308923 => {
            return privSwizzleBgrw4x16leRgb;
        },
        2684356744 => {
            return privSwizzleCopy33;
        },
        2701166728, 2717943944, 2734721160, 2952824968 => {
            return privSwizzleBgrwBgr;
        },
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareRgbaNonpremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleYRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565RgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgr565RgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraNonpremulRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulRgbaNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2197850248, 2415954056 => {},
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgrBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraPremulBgraNonpremulSrc;
                },
                1 => {
                    return privSwizzleBgraPremulBgraNonpremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2734721160, 2952824968 => {},
        else => {},
    }
    return null;
}

pub fn privPixelSwizzlerPrepareRgbaPremul(p: *PixelSwizzler, dst_pixfmt: PixelFormat, dst_palette: []u8, src_palette: []u8, blend: PixelBlend) ?PixelSwizzlerFunc {
    _ = p;
    _ = dst_palette;
    _ = src_palette;
    switch (dst_pixfmt.repr) {
        536870920 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleYRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleYRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485029 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgr565RgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgr565RgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2147485832 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgrRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164295816 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2164308923 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremul4x16leRgbaPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremul4x16leRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2181073032 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleSwapRgbxBgrx;
                },
                1 => {
                    return privSwizzleBgraPremulRgbaPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2684356744 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgrBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgrBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2701166728 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleBgraNonpremulBgraPremulSrc;
                },
                1 => {
                    return privSwizzleBgraNonpremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        2717943944 => {
            switch (@as(i32, blend)) {
                0 => {
                    return privSwizzleCopy44;
                },
                1 => {
                    return privSwizzleBgraPremulBgraPremulSrcOver;
                },
                else => {},
            }
            return null;
        },
        else => {},
    }
    return null;
}

pub fn privU32MaxOf4(a: u32, b: u32, c: u32, d: u32) u32 {
    return @as(u32, @max(@as(u32, @max(a, b)), @as(u32, @max(c, d))));
}

pub fn privSwizzleYccaBt601srSrcConvert4General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        var color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        color_1 &= 16777215;
        const previous_4 = up3;
        up3 += 1;
        color_1 |= (@as(u32, previous_4[0])) << 24;
        _ = dst.setColorU32ArgbNonpremulAt(x, y, color_1);
    }
}

pub fn privSwizzleYccaBt601srSrcConvert4BgraPremul(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    const stride: usize = dst.state.planes[0].stride;
    const row: [*]u8 = dst.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        var color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        color_1 &= 16777215;
        const previous_4 = up3;
        up3 += 1;
        color_1 |= (@as(u32, previous_4[0])) << 24;
        const ptr: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
        const dst_color: u32 = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(color_1);
        pokeU32LE(ptr, dst_color);
    }
}

pub fn privSwizzleYccaBt601srSrcOverConvert4General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        var color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        color_1 &= 16777215;
        const previous_4 = up3;
        up3 += 1;
        color_1 |= (@as(u32, previous_4[0])) << 24;
        _ = dst.compositeColorU32NonpremulAt(x, y, color_1);
    }
}

pub fn privSwizzleYccaBt601srSrcOverConvert4BgraPremul(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    const stride: usize = dst.state.planes[0].stride;
    const row: [*]u8 = dst.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        var color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        color_1 &= 16777215;
        const previous_4 = up3;
        up3 += 1;
        color_1 |= (@as(u32, previous_4[0])) << 24;
        const ptr: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
        var dst_color: u32 = peekU32LE(ptr);
        dst_color = privCompositePremulNonpremulU32Axxx(dst_color, color_1);
        pokeU32LE(ptr, dst_color);
    }
}

pub fn privSwizzleCmykConvert4General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        var r: u32 = @as(u32, previous_1[0]);
        const previous_2 = up1;
        up1 += 1;
        var g: u32 = @as(u32, previous_2[0]);
        const previous_3 = up2;
        up2 += 1;
        var b: u32 = @as(u32, previous_3[0]);
        const previous_4 = up3;
        up3 += 1;
        const w: u32 = @as(u32, previous_4[0]);
        r = ((r *% w) +% 127) / 255;
        g = ((g *% w) +% 127) / 255;
        b = ((b *% w) +% 127) / 255;
        _ = dst.setColorU32ArgbPremulAt(x, y, ((4278190080 | (r << 16)) | (g << 8)) | (b << 0));
    }
}

pub fn privSwizzleYcckConvert4General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8, arg_up3: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    var up3: [*]const u8 = arg_up3;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601frAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        var r: u32 = 255 -% (255 & (color_1 >> 16));
        var g: u32 = 255 -% (255 & (color_1 >> 8));
        var b: u32 = 255 -% (255 & (color_1 >> 0));
        const previous_4 = up3;
        up3 += 1;
        const w: u32 = @as(u32, previous_4[0]);
        r = ((r *% w) +% 127) / 255;
        g = ((g *% w) +% 127) / 255;
        b = ((b *% w) +% 127) / 255;
        _ = dst.setColorU32ArgbPremulAt(x, y, ((4278190080 | (r << 16)) | (g << 8)) | (b << 0));
    }
}

pub fn privSwizzleRgbConvert3General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = ((4278190080 | ((@as(u32, previous_1[0])) << 16)) | ((@as(u32, previous_2[0])) << 8)) | ((@as(u32, previous_3[0])) << 0);
        _ = dst.setColorU32ArgbPremulAt(x, y, color_1);
    }
}

pub fn privSwizzleYccBt601frConvert3General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601frAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        _ = dst.setColorU32ArgbPremulAt(x, y, color_1);
    }
}

pub fn privSwizzleYccBt601frConvert3Bgrx(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    const dst_stride: usize = dst.state.planes[0].stride;
    var dst_iter: [*]u8 = (dst.state.planes[0].ptr + (dst_stride *% (@as(usize, @intCast(y))))) + (4 *% (@as(usize, @intCast(x))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601frAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        pokeU32LE(dst_iter, color_1);
        dst_iter += 4;
    }
}

pub fn privSwizzleYccBt601frConvert3Rgbx(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    const dst_stride: usize = dst.state.planes[0].stride;
    var dst_iter: [*]u8 = (dst.state.planes[0].ptr + (dst_stride *% (@as(usize, @intCast(y))))) + (4 *% (@as(usize, @intCast(x))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601frAsColorU32Abgr(previous_1[0], previous_2[0], previous_3[0]);
        pokeU32LE(dst_iter, color_1);
        dst_iter += 4;
    }
}

pub fn privSwizzleYccBt601srConvert3General(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        _ = dst.setColorU32ArgbPremulAt(x, y, color_1);
    }
}

pub fn privSwizzleYccBt601srConvert3Bgrx(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    const dst_stride: usize = dst.state.planes[0].stride;
    var dst_iter: [*]u8 = (dst.state.planes[0].ptr + (dst_stride *% (@as(usize, @intCast(y))))) + (4 *% (@as(usize, @intCast(x))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601srAsColorU32(previous_1[0], previous_2[0], previous_3[0]);
        pokeU32LE(dst_iter, color_1);
        dst_iter += 4;
    }
}

pub fn privSwizzleYccBt601srConvert3Rgbx(dst: *PixelBuffer, arg_x: u32, x_end: u32, y: u32, arg_up0: [*]const u8, arg_up1: [*]const u8, arg_up2: [*]const u8) void {
    var x: u32 = arg_x;
    var up0: [*]const u8 = arg_up0;
    var up1: [*]const u8 = arg_up1;
    var up2: [*]const u8 = arg_up2;
    const dst_stride: usize = dst.state.planes[0].stride;
    var dst_iter: [*]u8 = (dst.state.planes[0].ptr + (dst_stride *% (@as(usize, @intCast(y))))) + (4 *% (@as(usize, @intCast(x))));
    while (x < x_end) : (x +%= 1) {
        const previous_1 = up0;
        up0 += 1;
        const previous_2 = up1;
        up1 += 1;
        const previous_3 = up2;
        up2 += 1;
        const color_1: u32 = color.colorYccBt601srAsColorU32Abgr(previous_1[0], previous_2[0], previous_3[0]);
        pokeU32LE(dst_iter, color_1);
        dst_iter += 4;
    }
}

fn privSwizzleYccUpsampleInvH1vnBox(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor_ignored: [*]const u8, src_len: usize, h1v2_bias_ignored: u32, first_column_ignored: bool, last_column_ignored: bool) [*]const u8 {
    _ = dst_ptr;
    _ = src_ptr_minor_ignored;
    _ = src_len;
    _ = h1v2_bias_ignored;
    _ = first_column_ignored;
    _ = last_column_ignored;
    return src_ptr_major;
}

fn privSwizzleYccUpsampleInvH2vnBox(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor_ignored: [*]const u8, arg_src_len: usize, h1v2_bias_ignored: u32, first_column_ignored: bool, last_column_ignored: bool) [*]const u8 {
    _ = src_ptr_minor_ignored;
    _ = h1v2_bias_ignored;
    _ = first_column_ignored;
    _ = last_column_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp: [*]const u8 = src_ptr_major;
    while (true) {
        const previous_1 = src_len;
        src_len -%= 1;
        if (!(previous_1 != 0)) break;
        const previous_2 = sp;
        sp += 1;
        const sv: u8 = previous_2[0];
        const previous_3 = dp;
        dp += 1;
        previous_3[0] = sv;
        const previous_4 = dp;
        dp += 1;
        previous_4[0] = sv;
    }
    return dst_ptr;
}

fn privSwizzleYccUpsampleInvH3vnBox(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor_ignored: [*]const u8, arg_src_len: usize, h1v2_bias_ignored: u32, first_column_ignored: bool, last_column_ignored: bool) [*]const u8 {
    _ = src_ptr_minor_ignored;
    _ = h1v2_bias_ignored;
    _ = first_column_ignored;
    _ = last_column_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp: [*]const u8 = src_ptr_major;
    while (true) {
        const previous_1 = src_len;
        src_len -%= 1;
        if (!(previous_1 != 0)) break;
        const previous_2 = sp;
        sp += 1;
        const sv: u8 = previous_2[0];
        const previous_3 = dp;
        dp += 1;
        previous_3[0] = sv;
        const previous_4 = dp;
        dp += 1;
        previous_4[0] = sv;
        const previous_5 = dp;
        dp += 1;
        previous_5[0] = sv;
    }
    return dst_ptr;
}

fn privSwizzleYccUpsampleInvH4vnBox(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor_ignored: [*]const u8, arg_src_len: usize, h1v2_bias_ignored: u32, first_column_ignored: bool, last_column_ignored: bool) [*]const u8 {
    _ = src_ptr_minor_ignored;
    _ = h1v2_bias_ignored;
    _ = first_column_ignored;
    _ = last_column_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp: [*]const u8 = src_ptr_major;
    while (true) {
        const previous_1 = src_len;
        src_len -%= 1;
        if (!(previous_1 != 0)) break;
        const previous_2 = sp;
        sp += 1;
        const sv: u8 = previous_2[0];
        const previous_3 = dp;
        dp += 1;
        previous_3[0] = sv;
        const previous_4 = dp;
        dp += 1;
        previous_4[0] = sv;
        const previous_5 = dp;
        dp += 1;
        previous_5[0] = sv;
        const previous_6 = dp;
        dp += 1;
        previous_6[0] = sv;
    }
    return dst_ptr;
}

pub fn privSwizzleYccUpsampleInvH1v2Triangle(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor: [*]const u8, arg_src_len: usize, h1v2_bias: u32, first_column_ignored: bool, last_column_ignored: bool) [*]const u8 {
    _ = first_column_ignored;
    _ = last_column_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp_major: [*]const u8 = src_ptr_major;
    var sp_minor: [*]const u8 = src_ptr_minor;
    while (true) {
        const previous_1 = src_len;
        src_len -%= 1;
        if (!(previous_1 != 0)) break;
        const previous_2 = dp;
        dp += 1;
        const previous_3 = sp_major;
        sp_major += 1;
        const previous_4 = sp_minor;
        sp_minor += 1;
        previous_2[0] = @as(u8, @truncate((((3 *% (@as(u32, previous_3[0]))) +% (1 *% (@as(u32, previous_4[0])))) +% h1v2_bias) >> 2));
    }
    return dst_ptr;
}

pub fn privSwizzleYccUpsampleInvH2v1Triangle(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor: [*]const u8, arg_src_len: usize, h1v2_bias_ignored: u32, first_column: bool, last_column: bool) [*]const u8 {
    _ = src_ptr_minor;
    _ = h1v2_bias_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp: [*]const u8 = src_ptr_major;
    if (first_column) {
        src_len -%= 1;
        if ((src_len <= 0) and last_column) {
            const previous_1 = sp;
            sp += 1;
            const sv: u8 = previous_1[0];
            const previous_2 = dp;
            dp += 1;
            previous_2[0] = sv;
            const previous_3 = dp;
            dp += 1;
            previous_3[0] = sv;
            return dst_ptr;
        }
        const svp1: u32 = @as(u32, sp[1]);
        const previous_4 = sp;
        sp += 1;
        const sv_1: u8 = previous_4[0];
        const previous_5 = dp;
        dp += 1;
        previous_5[0] = sv_1;
        const previous_6 = dp;
        dp += 1;
        previous_6[0] = @as(u8, @truncate((((3 *% @as(u32, sv_1)) +% svp1) +% 2) >> 2));
        if (src_len <= 0) {
            return dst_ptr;
        }
    }
    if (last_column) {
        src_len -%= 1;
    }
    while (src_len > 0) : (src_len -%= 1) {
        const svm1: u32 = @as(u32, (sp - 1)[0]);
        const svp1_1: u32 = @as(u32, sp[1]);
        const previous_7 = sp;
        sp += 1;
        const sv3: u32 = 3 *% @as(u32, previous_7[0]);
        const previous_8 = dp;
        dp += 1;
        previous_8[0] = @as(u8, @truncate(((sv3 +% svm1) +% 1) >> 2));
        const previous_9 = dp;
        dp += 1;
        previous_9[0] = @as(u8, @truncate(((sv3 +% svp1_1) +% 2) >> 2));
    }
    if (last_column) {
        const svm1_1: u32 = @as(u32, (sp - 1)[0]);
        const previous_10 = sp;
        sp += 1;
        const sv_2: u8 = previous_10[0];
        const previous_11 = dp;
        dp += 1;
        previous_11[0] = @as(u8, @truncate((((3 *% @as(u32, sv_2)) +% svm1_1) +% 1) >> 2));
        const previous_12 = dp;
        dp += 1;
        previous_12[0] = sv_2;
    }
    return dst_ptr;
}

fn privSwizzleYccUpsampleInvH2v2Triangle(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor: [*]const u8, arg_src_len: usize, h1v2_bias_ignored: u32, first_column: bool, last_column: bool, odd_column_rounding: u8) [*]const u8 {
    _ = h1v2_bias_ignored;
    var src_len: usize = arg_src_len;
    var dp: [*]u8 = dst_ptr;
    var sp_major: [*]const u8 = src_ptr_major;
    var sp_minor: [*]const u8 = src_ptr_minor;
    const oc: u8 = odd_column_rounding;
    if (first_column) {
        src_len -%= 1;
        if ((src_len <= 0) and last_column) {
            const previous_1 = sp_major;
            sp_major += 1;
            const previous_2 = sp_minor;
            sp_minor += 1;
            const sv: u32 = (12 *% (@as(u32, previous_1[0]))) +% (4 *% (@as(u32, previous_2[0])));
            const previous_3 = dp;
            dp += 1;
            previous_3[0] = @as(u8, @truncate((sv +% 8) >> 4));
            const previous_4 = dp;
            dp += 1;
            previous_4[0] = @as(u8, @truncate((sv +% @as(u32, oc)) >> 4));
            return dst_ptr;
        }
        const sv_major_m1: u32 = @as(u32, sp_major[0]);
        const sv_minor_m1: u32 = @as(u32, sp_minor[0]);
        const sv_major_p1: u32 = @as(u32, sp_major[1]);
        const sv_minor_p1: u32 = @as(u32, sp_minor[1]);
        const previous_5 = sp_major;
        sp_major += 1;
        const previous_6 = sp_minor;
        sp_minor += 1;
        const sv_1: u32 = (9 *% (@as(u32, previous_5[0]))) +% (3 *% (@as(u32, previous_6[0])));
        const previous_7 = dp;
        dp += 1;
        previous_7[0] = @as(u8, @truncate((((sv_1 +% (3 *% sv_major_m1)) +% sv_minor_m1) +% 8) >> 4));
        const previous_8 = dp;
        dp += 1;
        previous_8[0] = @as(u8, @truncate((((sv_1 +% (3 *% sv_major_p1)) +% sv_minor_p1) +% @as(u32, oc)) >> 4));
        if (src_len <= 0) {
            return dst_ptr;
        }
    }
    if (last_column) {
        src_len -%= 1;
    }
    while (src_len > 0) : (src_len -%= 1) {
        const sv_major_m1_1: u32 = @as(u32, (sp_major - 1)[0]);
        const sv_minor_m1_1: u32 = @as(u32, (sp_minor - 1)[0]);
        const sv_major_p1_1: u32 = @as(u32, sp_major[1]);
        const sv_minor_p1_1: u32 = @as(u32, sp_minor[1]);
        const previous_9 = sp_major;
        sp_major += 1;
        const previous_10 = sp_minor;
        sp_minor += 1;
        const sv_2: u32 = (9 *% (@as(u32, previous_9[0]))) +% (3 *% (@as(u32, previous_10[0])));
        const previous_11 = dp;
        dp += 1;
        previous_11[0] = @as(u8, @truncate((((sv_2 +% (3 *% sv_major_m1_1)) +% sv_minor_m1_1) +% 8) >> 4));
        const previous_12 = dp;
        dp += 1;
        previous_12[0] = @as(u8, @truncate((((sv_2 +% (3 *% sv_major_p1_1)) +% sv_minor_p1_1) +% @as(u32, oc)) >> 4));
    }
    if (last_column) {
        const sv_major_m1_2: u32 = @as(u32, (sp_major - 1)[0]);
        const sv_minor_m1_2: u32 = @as(u32, (sp_minor - 1)[0]);
        const sv_major_p1_2: u32 = @as(u32, sp_major[0]);
        const sv_minor_p1_2: u32 = @as(u32, sp_minor[0]);
        const previous_13 = sp_major;
        sp_major += 1;
        const previous_14 = sp_minor;
        sp_minor += 1;
        const sv_3: u32 = (9 *% (@as(u32, previous_13[0]))) +% (3 *% (@as(u32, previous_14[0])));
        const previous_15 = dp;
        dp += 1;
        previous_15[0] = @as(u8, @truncate((((sv_3 +% (3 *% sv_major_m1_2)) +% sv_minor_m1_2) +% 8) >> 4));
        const previous_16 = dp;
        dp += 1;
        previous_16[0] = @as(u8, @truncate((((sv_3 +% (3 *% sv_major_p1_2)) +% sv_minor_p1_2) +% @as(u32, oc)) >> 4));
    }
    return dst_ptr;
}

pub fn privSwizzleYccUpsampleInvH2v2TriangleLibjpeg(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor: [*]const u8, src_len: usize, h1v2_bias_ignored: u32, first_column: bool, last_column: bool) [*]const u8 {
    return privSwizzleYccUpsampleInvH2v2Triangle(dst_ptr, src_ptr_major, src_ptr_minor, src_len, h1v2_bias_ignored, first_column, last_column, 7);
}

pub fn privSwizzleYccUpsampleInvH2v2TriangleLibwebp(dst_ptr: [*]u8, src_ptr_major: [*]const u8, src_ptr_minor: [*]const u8, src_len: usize, h1v2_bias_ignored: u32, first_column: bool, last_column: bool) [*]const u8 {
    return privSwizzleYccUpsampleInvH2v2Triangle(dst_ptr, src_ptr_major, src_ptr_minor, src_len, h1v2_bias_ignored, first_column, last_column, 8);
}

pub fn privSwizzleHasTriangleUpsampler(inv_h: u32, inv_v: u32) u32 {
    if (inv_h == 1) {
        return @as(u32, @intFromBool(inv_v == 2));
    } else if (inv_h == 2) {
        return @as(u32, @intFromBool((inv_v == 1) or (inv_v == 2)));
    }
    return 0;
}

fn privSwizzleYcckGeneralTriangleFilterEdgeRow(dst: *PixelBuffer, width: u32, y: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, src_ptr3: [*]const u8, stride0: u32, stride1: u32, stride2: u32, stride3: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_h3: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, inv_v3: u32, half_width_for_2to1: u32, h1v2_bias: u32, scratch_buffer_2k_ptr: [*]u8, upfunc0: ?SwizzleYccUpsampleFunc, upfunc1: ?SwizzleYccUpsampleFunc, upfunc2: ?SwizzleYccUpsampleFunc, upfunc3: ?SwizzleYccUpsampleFunc, conv4func: ?SwizzleYccConvert4Func) void {
    const src0: [*]const u8 = src_ptr0 + (@as(usize, @intCast(y / inv_v0)) *% @as(usize, @intCast(stride0)));
    const src1: [*]const u8 = src_ptr1 + (@as(usize, @intCast(y / inv_v1)) *% @as(usize, @intCast(stride1)));
    const src2: [*]const u8 = src_ptr2 + (@as(usize, @intCast(y / inv_v2)) *% @as(usize, @intCast(stride2)));
    const src3: [*]const u8 = src_ptr3 + (@as(usize, @intCast(y / inv_v3)) *% @as(usize, @intCast(stride3)));
    var total_src_len0: u32 = 0;
    var total_src_len1: u32 = 0;
    var total_src_len2: u32 = 0;
    var total_src_len3: u32 = 0;
    var x: u32 = 0;
    while (x < width) {
        const first_column: bool = x == 0;
        var end: u32 = x +% 480;
        if (end > width) {
            end = width;
        }
        const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
        const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
        const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
        const src_len3: u32 = (((end -% x) +% inv_h3) -% 1) / inv_h3;
        total_src_len0 +%= src_len0;
        total_src_len1 +%= src_len1;
        total_src_len2 +%= src_len2;
        total_src_len3 +%= src_len3;
        const src_ptr_x0: [*]const u8 = src0 + @as(usize, @intCast(x / inv_h0));
        const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src_ptr_x0, src_ptr_x0, @as(usize, @intCast(src_len0)), h1v2_bias, first_column, total_src_len0 >= half_width_for_2to1);
        const src_ptr_x1: [*]const u8 = src1 + @as(usize, @intCast(x / inv_h1));
        const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 480), src_ptr_x1, src_ptr_x1, @as(usize, @intCast(src_len1)), h1v2_bias, first_column, total_src_len1 >= half_width_for_2to1);
        const src_ptr_x2: [*]const u8 = src2 + @as(usize, @intCast(x / inv_h2));
        const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 960), src_ptr_x2, src_ptr_x2, @as(usize, @intCast(src_len2)), h1v2_bias, first_column, total_src_len2 >= half_width_for_2to1);
        const src_ptr_x3: [*]const u8 = src3 + @as(usize, @intCast(x / inv_h3));
        const up3: [*]const u8 = upfunc3.?((scratch_buffer_2k_ptr + 1440), src_ptr_x3, src_ptr_x3, @as(usize, @intCast(src_len3)), h1v2_bias, first_column, total_src_len3 >= half_width_for_2to1);
        conv4func.?(dst, x, end, y, up0, up1, up2, up3);
        x = end;
    }
}

pub fn privSwizzleYcckGeneralTriangleFilter(dst: *PixelBuffer, x_min_incl: u32, x_max_excl: u32, y_min_incl: u32, y_max_excl: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, src_ptr3: [*]const u8, stride0: u32, stride1: u32, stride2: u32, stride3: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_h3: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, inv_v3: u32, half_width_for_2to1: u32, half_height_for_2to1: u32, scratch_buffer_2k_ptr: [*]u8, upfuncs: *[4][4]?SwizzleYccUpsampleFunc, conv4func: ?SwizzleYccConvert4Func) void {
    if ((x_min_incl != 0) or (y_min_incl != 0)) {
        return;
    }
    const upfunc0: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h0 -% 1) & 3))][@as(usize, @intCast((inv_v0 -% 1) & 3))];
    const upfunc1: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h1 -% 1) & 3))][@as(usize, @intCast((inv_v1 -% 1) & 3))];
    const upfunc2: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h2 -% 1) & 3))][@as(usize, @intCast((inv_v2 -% 1) & 3))];
    const upfunc3: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h3 -% 1) & 3))][@as(usize, @intCast((inv_v3 -% 1) & 3))];
    var h1v2_bias: u32 = 1;
    privSwizzleYcckGeneralTriangleFilterEdgeRow(dst, x_max_excl, 0, src_ptr0, src_ptr1, src_ptr2, src_ptr3, stride0, stride1, stride2, stride3, inv_h0, inv_h1, inv_h2, inv_h3, inv_v0, inv_v1, inv_v2, inv_v3, half_width_for_2to1, h1v2_bias, scratch_buffer_2k_ptr, upfunc0, upfunc1, upfunc2, upfunc3, conv4func);
    h1v2_bias = 2;
    const last_row: bool = y_max_excl == (2 *% half_height_for_2to1);
    const middle_y_max_excl: u32 = (if (last_row) (y_max_excl -% 1) else y_max_excl);
    var y: u32 = 0;
    {
        y = 1;
        while (y < middle_y_max_excl) : (y +%= 1) {
            const src0_major: [*]const u8 = src_ptr0 + (@as(usize, @intCast(y / inv_v0)) *% @as(usize, @intCast(stride0)));
            const src0_minor: [*]const u8 = (if (inv_v0 != 2) src0_major else (if ((y & 1) != 0) (src0_major + @as(usize, @intCast(stride0))) else (src0_major - @as(usize, @intCast(stride0)))));
            const src1_major: [*]const u8 = src_ptr1 + (@as(usize, @intCast(y / inv_v1)) *% @as(usize, @intCast(stride1)));
            const src1_minor: [*]const u8 = (if (inv_v1 != 2) src1_major else (if ((y & 1) != 0) (src1_major + @as(usize, @intCast(stride1))) else (src1_major - @as(usize, @intCast(stride1)))));
            const src2_major: [*]const u8 = src_ptr2 + (@as(usize, @intCast(y / inv_v2)) *% @as(usize, @intCast(stride2)));
            const src2_minor: [*]const u8 = (if (inv_v2 != 2) src2_major else (if ((y & 1) != 0) (src2_major + @as(usize, @intCast(stride2))) else (src2_major - @as(usize, @intCast(stride2)))));
            const src3_major: [*]const u8 = src_ptr3 + (@as(usize, @intCast(y / inv_v3)) *% @as(usize, @intCast(stride3)));
            const src3_minor: [*]const u8 = (if (inv_v3 != 2) src3_major else (if ((y & 1) != 0) (src3_major + @as(usize, @intCast(stride3))) else (src3_major - @as(usize, @intCast(stride3)))));
            var total_src_len0: u32 = 0;
            var total_src_len1: u32 = 0;
            var total_src_len2: u32 = 0;
            var total_src_len3: u32 = 0;
            var x: u32 = 0;
            while (x < x_max_excl) {
                const first_column: bool = x == 0;
                var end: u32 = x +% 480;
                if (end > x_max_excl) {
                    end = x_max_excl;
                }
                const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
                const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
                const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
                const src_len3: u32 = (((end -% x) +% inv_h3) -% 1) / inv_h3;
                total_src_len0 +%= src_len0;
                total_src_len1 +%= src_len1;
                total_src_len2 +%= src_len2;
                total_src_len3 +%= src_len3;
                const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src0_major + @as(usize, @intCast(x / inv_h0)), src0_minor + @as(usize, @intCast(x / inv_h0)), @as(usize, @intCast(src_len0)), h1v2_bias, first_column, total_src_len0 >= half_width_for_2to1);
                const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 480), src1_major + @as(usize, @intCast(x / inv_h1)), src1_minor + @as(usize, @intCast(x / inv_h1)), @as(usize, @intCast(src_len1)), h1v2_bias, first_column, total_src_len1 >= half_width_for_2to1);
                const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 960), src2_major + @as(usize, @intCast(x / inv_h2)), src2_minor + @as(usize, @intCast(x / inv_h2)), @as(usize, @intCast(src_len2)), h1v2_bias, first_column, total_src_len2 >= half_width_for_2to1);
                const up3: [*]const u8 = upfunc3.?((scratch_buffer_2k_ptr + 1440), src3_major + @as(usize, @intCast(x / inv_h3)), src3_minor + @as(usize, @intCast(x / inv_h3)), @as(usize, @intCast(src_len3)), h1v2_bias, first_column, total_src_len3 >= half_width_for_2to1);
                conv4func.?(dst, x, end, y, up0, up1, up2, up3);
                x = end;
            }
            h1v2_bias ^= 3;
        }
    }
    if (middle_y_max_excl != y_max_excl) {
        privSwizzleYcckGeneralTriangleFilterEdgeRow(dst, x_max_excl, middle_y_max_excl, src_ptr0, src_ptr1, src_ptr2, src_ptr3, stride0, stride1, stride2, stride3, inv_h0, inv_h1, inv_h2, inv_h3, inv_v0, inv_v1, inv_v2, inv_v3, half_width_for_2to1, h1v2_bias, scratch_buffer_2k_ptr, upfunc0, upfunc1, upfunc2, upfunc3, conv4func);
    }
}

fn privSwizzleYccGeneralTriangleFilterEdgeRow(dst: *PixelBuffer, width: u32, y: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, stride0: u32, stride1: u32, stride2: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, half_width_for_2to1: u32, h1v2_bias: u32, scratch_buffer_2k_ptr: [*]u8, upfunc0: ?SwizzleYccUpsampleFunc, upfunc1: ?SwizzleYccUpsampleFunc, upfunc2: ?SwizzleYccUpsampleFunc, conv3func: ?SwizzleYccConvert3Func) void {
    const src0: [*]const u8 = src_ptr0 + (@as(usize, @intCast(y / inv_v0)) *% @as(usize, @intCast(stride0)));
    const src1: [*]const u8 = src_ptr1 + (@as(usize, @intCast(y / inv_v1)) *% @as(usize, @intCast(stride1)));
    const src2: [*]const u8 = src_ptr2 + (@as(usize, @intCast(y / inv_v2)) *% @as(usize, @intCast(stride2)));
    var total_src_len0: u32 = 0;
    var total_src_len1: u32 = 0;
    var total_src_len2: u32 = 0;
    var x: u32 = 0;
    while (x < width) {
        const first_column: bool = x == 0;
        var end: u32 = x +% 672;
        if (end > width) {
            end = width;
        }
        const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
        const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
        const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
        total_src_len0 +%= src_len0;
        total_src_len1 +%= src_len1;
        total_src_len2 +%= src_len2;
        const src_ptr_x0: [*]const u8 = src0 + @as(usize, @intCast(x / inv_h0));
        const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src_ptr_x0, src_ptr_x0, @as(usize, @intCast(src_len0)), h1v2_bias, first_column, total_src_len0 >= half_width_for_2to1);
        const src_ptr_x1: [*]const u8 = src1 + @as(usize, @intCast(x / inv_h1));
        const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 672), src_ptr_x1, src_ptr_x1, @as(usize, @intCast(src_len1)), h1v2_bias, first_column, total_src_len1 >= half_width_for_2to1);
        const src_ptr_x2: [*]const u8 = src2 + @as(usize, @intCast(x / inv_h2));
        const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 1344), src_ptr_x2, src_ptr_x2, @as(usize, @intCast(src_len2)), h1v2_bias, first_column, total_src_len2 >= half_width_for_2to1);
        conv3func.?(dst, x, end, y, up0, up1, up2);
        x = end;
    }
}

pub fn privSwizzleYccGeneralTriangleFilter(dst: *PixelBuffer, x_min_incl: u32, x_max_excl: u32, y_min_incl: u32, y_max_excl: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, stride0: u32, stride1: u32, stride2: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, half_width_for_2to1: u32, half_height_for_2to1: u32, scratch_buffer_2k_ptr: [*]u8, upfuncs: *[4][4]?SwizzleYccUpsampleFunc, conv3func: ?SwizzleYccConvert3Func) void {
    if ((x_min_incl != 0) or (y_min_incl != 0)) {
        return;
    }
    const upfunc0: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h0 -% 1) & 3))][@as(usize, @intCast((inv_v0 -% 1) & 3))];
    const upfunc1: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h1 -% 1) & 3))][@as(usize, @intCast((inv_v1 -% 1) & 3))];
    const upfunc2: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h2 -% 1) & 3))][@as(usize, @intCast((inv_v2 -% 1) & 3))];
    var h1v2_bias: u32 = 1;
    privSwizzleYccGeneralTriangleFilterEdgeRow(dst, x_max_excl, 0, src_ptr0, src_ptr1, src_ptr2, stride0, stride1, stride2, inv_h0, inv_h1, inv_h2, inv_v0, inv_v1, inv_v2, half_width_for_2to1, h1v2_bias, scratch_buffer_2k_ptr, upfunc0, upfunc1, upfunc2, conv3func);
    h1v2_bias = 2;
    const last_row: bool = y_max_excl == (2 *% half_height_for_2to1);
    const middle_y_max_excl: u32 = (if (last_row) (y_max_excl -% 1) else y_max_excl);
    var y: u32 = 0;
    {
        y = 1;
        while (y < middle_y_max_excl) : (y +%= 1) {
            const src0_major: [*]const u8 = src_ptr0 + (@as(usize, @intCast(y / inv_v0)) *% @as(usize, @intCast(stride0)));
            const src0_minor: [*]const u8 = (if (inv_v0 != 2) src0_major else (if ((y & 1) != 0) (src0_major + @as(usize, @intCast(stride0))) else (src0_major - @as(usize, @intCast(stride0)))));
            const src1_major: [*]const u8 = src_ptr1 + (@as(usize, @intCast(y / inv_v1)) *% @as(usize, @intCast(stride1)));
            const src1_minor: [*]const u8 = (if (inv_v1 != 2) src1_major else (if ((y & 1) != 0) (src1_major + @as(usize, @intCast(stride1))) else (src1_major - @as(usize, @intCast(stride1)))));
            const src2_major: [*]const u8 = src_ptr2 + (@as(usize, @intCast(y / inv_v2)) *% @as(usize, @intCast(stride2)));
            const src2_minor: [*]const u8 = (if (inv_v2 != 2) src2_major else (if ((y & 1) != 0) (src2_major + @as(usize, @intCast(stride2))) else (src2_major - @as(usize, @intCast(stride2)))));
            var total_src_len0: u32 = 0;
            var total_src_len1: u32 = 0;
            var total_src_len2: u32 = 0;
            var x: u32 = 0;
            while (x < x_max_excl) {
                const first_column: bool = x == 0;
                var end: u32 = x +% 672;
                if (end > x_max_excl) {
                    end = x_max_excl;
                }
                const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
                const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
                const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
                total_src_len0 +%= src_len0;
                total_src_len1 +%= src_len1;
                total_src_len2 +%= src_len2;
                const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src0_major + @as(usize, @intCast(x / inv_h0)), src0_minor + @as(usize, @intCast(x / inv_h0)), @as(usize, @intCast(src_len0)), h1v2_bias, first_column, total_src_len0 >= half_width_for_2to1);
                const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 672), src1_major + @as(usize, @intCast(x / inv_h1)), src1_minor + @as(usize, @intCast(x / inv_h1)), @as(usize, @intCast(src_len1)), h1v2_bias, first_column, total_src_len1 >= half_width_for_2to1);
                const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 1344), src2_major + @as(usize, @intCast(x / inv_h2)), src2_minor + @as(usize, @intCast(x / inv_h2)), @as(usize, @intCast(src_len2)), h1v2_bias, first_column, total_src_len2 >= half_width_for_2to1);
                conv3func.?(dst, x, end, y, up0, up1, up2);
                x = end;
            }
            h1v2_bias ^= 3;
        }
    }
    if (middle_y_max_excl != y_max_excl) {
        privSwizzleYccGeneralTriangleFilterEdgeRow(dst, x_max_excl, middle_y_max_excl, src_ptr0, src_ptr1, src_ptr2, stride0, stride1, stride2, inv_h0, inv_h1, inv_h2, inv_v0, inv_v1, inv_v2, half_width_for_2to1, h1v2_bias, scratch_buffer_2k_ptr, upfunc0, upfunc1, upfunc2, conv3func);
    }
}

pub fn privSwizzleYccGeneralBoxFilter(dst: *PixelBuffer, x_min_incl: u32, x_max_excl: u32, y_min_incl: u32, y_max_excl: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, stride0: u32, stride1: u32, stride2: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, half_width_for_2to1: u32, half_height_for_2to1: u32, scratch_buffer_2k_ptr: [*]u8, upfuncs: *[4][4]?SwizzleYccUpsampleFunc, conv3func: ?SwizzleYccConvert3Func) void {
    _ = half_width_for_2to1;
    _ = half_height_for_2to1;
    const upfunc0: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h0 -% 1) & 3))][@as(usize, @intCast((inv_v0 -% 1) & 3))];
    const upfunc1: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h1 -% 1) & 3))][@as(usize, @intCast((inv_v1 -% 1) & 3))];
    const upfunc2: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h2 -% 1) & 3))][@as(usize, @intCast((inv_v2 -% 1) & 3))];
    var y: u32 = 0;
    {
        y = y_min_incl;
        while (y < y_max_excl) : (y +%= 1) {
            const src0_major: [*]const u8 = src_ptr0 + (@as(usize, @intCast((y -% y_min_incl) / inv_v0)) *% @as(usize, @intCast(stride0)));
            const src1_major: [*]const u8 = src_ptr1 + (@as(usize, @intCast((y -% y_min_incl) / inv_v1)) *% @as(usize, @intCast(stride1)));
            const src2_major: [*]const u8 = src_ptr2 + (@as(usize, @intCast((y -% y_min_incl) / inv_v2)) *% @as(usize, @intCast(stride2)));
            var x: u32 = x_min_incl;
            while (x < x_max_excl) {
                var end: u32 = x +% 672;
                if (end > x_max_excl) {
                    end = x_max_excl;
                }
                const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
                const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
                const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
                const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src0_major + @as(usize, @intCast((x -% x_min_incl) / inv_h0)), src0_major + @as(usize, @intCast((x -% x_min_incl) / inv_h0)), @as(usize, @intCast(src_len0)), 0, false, false);
                const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 672), src1_major + @as(usize, @intCast((x -% x_min_incl) / inv_h1)), src1_major + @as(usize, @intCast((x -% x_min_incl) / inv_h1)), @as(usize, @intCast(src_len1)), 0, false, false);
                const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 1344), src2_major + @as(usize, @intCast((x -% x_min_incl) / inv_h2)), src2_major + @as(usize, @intCast((x -% x_min_incl) / inv_h2)), @as(usize, @intCast(src_len2)), 0, false, false);
                conv3func.?(dst, x, end, y, up0, up1, up2);
                x = end;
            }
        }
    }
}

pub fn privSwizzleYcckGeneralBoxFilter(dst: *PixelBuffer, x_min_incl: u32, x_max_excl: u32, y_min_incl: u32, y_max_excl: u32, src_ptr0: [*]const u8, src_ptr1: [*]const u8, src_ptr2: [*]const u8, src_ptr3: [*]const u8, stride0: u32, stride1: u32, stride2: u32, stride3: u32, inv_h0: u32, inv_h1: u32, inv_h2: u32, inv_h3: u32, inv_v0: u32, inv_v1: u32, inv_v2: u32, inv_v3: u32, half_width_for_2to1: u32, half_height_for_2to1: u32, scratch_buffer_2k_ptr: [*]u8, upfuncs: *[4][4]?SwizzleYccUpsampleFunc, conv4func: ?SwizzleYccConvert4Func) void {
    _ = half_width_for_2to1;
    _ = half_height_for_2to1;
    const upfunc0: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h0 -% 1) & 3))][@as(usize, @intCast((inv_v0 -% 1) & 3))];
    const upfunc1: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h1 -% 1) & 3))][@as(usize, @intCast((inv_v1 -% 1) & 3))];
    const upfunc2: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h2 -% 1) & 3))][@as(usize, @intCast((inv_v2 -% 1) & 3))];
    const upfunc3: ?SwizzleYccUpsampleFunc = upfuncs.*[@as(usize, @intCast((inv_h3 -% 1) & 3))][@as(usize, @intCast((inv_v3 -% 1) & 3))];
    var y: u32 = 0;
    {
        y = y_min_incl;
        while (y < y_max_excl) : (y +%= 1) {
            const src0_major: [*]const u8 = src_ptr0 + (@as(usize, @intCast((y -% y_min_incl) / inv_v0)) *% @as(usize, @intCast(stride0)));
            const src1_major: [*]const u8 = src_ptr1 + (@as(usize, @intCast((y -% y_min_incl) / inv_v1)) *% @as(usize, @intCast(stride1)));
            const src2_major: [*]const u8 = src_ptr2 + (@as(usize, @intCast((y -% y_min_incl) / inv_v2)) *% @as(usize, @intCast(stride2)));
            const src3_major: [*]const u8 = src_ptr3 + (@as(usize, @intCast((y -% y_min_incl) / inv_v3)) *% @as(usize, @intCast(stride3)));
            var x: u32 = x_min_incl;
            while (x < x_max_excl) {
                var end: u32 = x +% 480;
                if (end > x_max_excl) {
                    end = x_max_excl;
                }
                const src_len0: u32 = (((end -% x) +% inv_h0) -% 1) / inv_h0;
                const src_len1: u32 = (((end -% x) +% inv_h1) -% 1) / inv_h1;
                const src_len2: u32 = (((end -% x) +% inv_h2) -% 1) / inv_h2;
                const src_len3: u32 = (((end -% x) +% inv_h3) -% 1) / inv_h3;
                const up0: [*]const u8 = upfunc0.?((scratch_buffer_2k_ptr + 0), src0_major + @as(usize, @intCast((x -% x_min_incl) / inv_h0)), src0_major + @as(usize, @intCast((x -% x_min_incl) / inv_h0)), @as(usize, @intCast(src_len0)), 0, false, false);
                const up1: [*]const u8 = upfunc1.?((scratch_buffer_2k_ptr + 480), src1_major + @as(usize, @intCast((x -% x_min_incl) / inv_h1)), src1_major + @as(usize, @intCast((x -% x_min_incl) / inv_h1)), @as(usize, @intCast(src_len1)), 0, false, false);
                const up2: [*]const u8 = upfunc2.?((scratch_buffer_2k_ptr + 960), src2_major + @as(usize, @intCast((x -% x_min_incl) / inv_h2)), src2_major + @as(usize, @intCast((x -% x_min_incl) / inv_h2)), @as(usize, @intCast(src_len2)), 0, false, false);
                const up3: [*]const u8 = upfunc3.?((scratch_buffer_2k_ptr + 1440), src3_major + @as(usize, @intCast((x -% x_min_incl) / inv_h3)), src3_major + @as(usize, @intCast((x -% x_min_incl) / inv_h3)), @as(usize, @intCast(src_len3)), 0, false, false);
                conv4func.?(dst, x, end, y, up0, up1, up2, up3);
                x = end;
            }
        }
    }
}

fn privSwizzleFlattenedLength(width: u32, height: u32, stride: u32) u64 {
    if (height == 0) {
        return 0;
    }
    const w: u64 = @as(u64, width);
    const h: u64 = @as(u64, height);
    const s: u64 = @as(u64, stride);
    return ((h -% 1) *% s) +% w;
}
