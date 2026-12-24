//! Compatibility with the initial port. New callers can use Image, Json and Cbor.
const common = @import("common.zig");
pub const DecodeError = common.DecodeError;
pub const DynIoBuffer = common.DynIoBuffer;
pub const QuirkSetting = common.QuirkSetting;

const events = @import("events.zig");
pub const JsonOptions = events.JsonOptions;
pub const Event = events.Event;
pub const decodeJson = events.decodeJson;
pub const decodeCbor = events.decodeCbor;

const compression = @import("compression.zig");
pub const CompressionFormat = compression.CompressionFormat;
pub fn decompress(allocator: @import("std").mem.Allocator, format: CompressionFormat, data: []const u8) DecodeError![]u8 {
    return compression.decompress(allocator, data, format);
}

const image = @import("decode.zig");
pub const ImageInfo = image.ImageInfo;
pub const DecodedImage = image.DecodedImage;
pub const ImageOptions = image.ImageOptions;
pub const MetadataHandler = image.MetadataHandler;
pub const decodeImage = image.decodeImage;
pub const decodeImageWithOptions = image.decodeImageWithOptions;
pub const decodeImageInfo = image.decodeImageInfo;
