//! Pure-Zig SPIR-V 1.3 specification types, multi-section module builder,
//! structural validator, bytecode reflector, disassembler, and built-in
//! UI/material shaders requiring zero external shader compilers.
pub const spec = @import("spec.zig");
pub const types = @import("types.zig");
pub const module = @import("module.zig");
pub const validator = @import("validator.zig");
pub const reflect = @import("reflect.zig");
pub const disasm = @import("disasm.zig");
pub const shaders = @import("shaders.zig");

pub const Op = spec.Op;
pub const Capability = spec.Capability;
pub const ExecutionModel = spec.ExecutionModel;
pub const StorageClass = spec.StorageClass;
pub const Decoration = spec.Decoration;
pub const BuiltIn = spec.BuiltIn;
pub const GlslStd450 = spec.GlslStd450;
pub const ModuleBuilder = module.ModuleBuilder;
pub const ModuleReflection = types.ModuleReflection;

test {
    @import("std").testing.refAllDecls(@This());
}
