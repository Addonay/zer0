//! Wuffs image decoders, compression, JSON, CBOR and hashes in pure Zig.
//!
//!     const wuffs = @import("wuffs");
//!     var img = try wuffs.Image.decode(allocator, bytes, .rgba8);
//!     defer img.deinit();
//!
//! Use Image.info for dimensions, Image.read for an std.Io.Reader, and
//! Image.decodeInto for caller-owned pixels. See README.md for the other APIs.
//!
//! The portable algorithms derive from Wuffs v0.4.0-alpha.13. In the codec
//! state machines 0 starts a call, small states resume a suspended call,
//! and 1000+ states encode branches within that call.
// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

pub const Image = @import("Image.zig");
pub const Format = @import("format.zig").Format;
pub const detect = @import("format.zig").detect;
pub const decode = Image.decode;
pub const info = Image.info;

pub const Json = @import("Json.zig");
pub const Cbor = @import("Cbor.zig");
pub const Event = @import("events.zig").Event;
pub const Compression = @import("compression.zig");
pub const decompress = Compression.decompress;
pub const QuirkSetting = @import("common.zig").QuirkSetting;

pub const adler32 = raw.adler32;
pub const crc32 = raw.crc32;
pub const crc64 = raw.crc64;
pub const sha256 = raw.sha256;
pub const xxhash32 = raw.xxhash32;
pub const xxhash64 = raw.xxhash64;

pub const base16 = raw.base16;
pub const base64 = raw.base64;
pub const utf8 = raw.utf8;
pub const strconv = raw.strconv;

/// The full low-level API, including all 30 codec modules.
pub const raw = @import("raw.zig");
pub const aux = raw.aux;

test {
    _ = @import("tests.zig");
    _ = @import("api_test.zig");
}
