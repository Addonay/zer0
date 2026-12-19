//! zer0 scene graph, property trees, paint records, stacking contexts,
//! batching, render graph compiler, transient resource aliasing, damage
//! tracking, raster cache, presenter state machine, hit history, and linear
//! premultiplied visual oracle (spec/13, 14, 15, 17, 42, 45).
pub const ids = @import("ids.zig");
pub const errors = @import("errors.zig");
pub const color_space = @import("color_space.zig");
pub const geometry = @import("geometry.zig");
pub const transform_tree = @import("transform_tree.zig");
pub const clip_tree = @import("clip_tree.zig");
pub const effect_tree = @import("effect_tree.zig");
pub const path = @import("path.zig");
pub const gradient = @import("gradient.zig");
pub const paint_record = @import("paint_record.zig");
pub const stacking = @import("stacking.zig");
pub const batcher = @import("batcher.zig");
pub const snapshot = @import("snapshot.zig");
pub const patch = @import("patch.zig");
pub const damage = @import("damage.zig");
pub const raster_cache = @import("raster_cache.zig");
pub const picking = @import("picking.zig");
pub const resource_pool = @import("resource_pool.zig");
pub const render_graph = @import("render_graph.zig");
pub const blur_plan = @import("blur_plan.zig");
pub const lease_protocol = @import("lease_protocol.zig");
pub const presenter = @import("presenter.zig");
pub const cpu_oracle = @import("cpu_oracle.zig");
pub const ui_bridge = @import("ui_bridge.zig");
pub const compositor = @import("compositor.zig");
pub const test_suite = @import("test_suite.zig");

pub const SceneVersion = ids.SceneVersion;
pub const LinearPremul = color_space.LinearPremul;
pub const BlendMode = color_space.BlendMode;
pub const CornerRadii = geometry.CornerRadii;
pub const RoundedRect = geometry.RoundedRect;
pub const InkBounds = geometry.InkBounds;
pub const Mat4 = geometry.Mat4;
pub const TransformTree = transform_tree.TransformTree;
pub const ClipTree = clip_tree.ClipTree;
pub const EffectTree = effect_tree.EffectTree;
pub const Path2D = path.Path2D;
pub const Gradient = gradient.Gradient;
pub const PaintRecord = paint_record.PaintRecord;
pub const StackingTree = stacking.StackingTree;
pub const SceneSnapshot = snapshot.SceneSnapshot;
pub const ScenePatch = patch.ScenePatch;
pub const DamageTracker = damage.DamageTracker;
pub const RasterCache = raster_cache.RasterCache;
pub const HitHistory = picking.HitHistory;
pub const AliasingAllocator = resource_pool.AliasingAllocator;
pub const RenderGraph = render_graph.RenderGraph;
pub const LeaseProtocol = lease_protocol.LeaseProtocol;
pub const PresenterMachine = presenter.PresenterMachine;
pub const Compositor = compositor.Compositor;
pub const Error = errors.Error;

test {
    @import("std").testing.refAllDecls(@This());
}
