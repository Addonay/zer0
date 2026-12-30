//! zer0 animation, analytic spring physics, easing/Hermite handoffs, timelines,
//! transitions, gesture physics, coupled simulations, shared elements, and
//! quality review diagnostics (spec/18, spec/19, spec/27, spec/28, spec/47).
pub const ids = @import("ids.zig");
pub const errors = @import("errors.zig");
pub const tolerances = @import("tolerances.zig");
pub const clock = @import("clock.zig");
pub const reduced_motion = @import("reduced_motion.zig");
pub const spring_params = @import("spring_params.zig");
pub const spring_solver = @import("spring_solver.zig");
pub const spring_presets = @import("spring_presets.zig");
pub const spring_nd = @import("spring_nd.zig");
pub const easing = @import("easing.zig");
pub const tween = @import("tween.zig");
pub const blend = @import("blend.zig");
pub const track = @import("track.zig");
pub const path_motion = @import("path_motion.zig");
pub const timeline = @import("timeline.zig");
pub const velocity_tracker = @import("velocity_tracker.zig");
pub const inertia = @import("inertia.zig");
pub const rubberband = @import("rubberband.zig");
pub const snap = @import("snap.zig");
pub const tilt_card = @import("tilt_card.zig");
pub const simulation = @import("simulation.zig");
pub const shared_element = @import("shared_element.zig");
pub const trace = @import("trace.zig");
pub const engine = @import("engine.zig");
pub const layout_transition = @import("layout_transition.zig");
pub const stagger = @import("stagger.zig");
pub const keyframe = @import("keyframe.zig");
pub const gesture_spring = @import("gesture_spring.zig");
pub const particles = @import("particles.zig");

pub const TrackId = ids.TrackId;
pub const TrackKey = ids.TrackKey;
pub const ChannelId = ids.ChannelId;
pub const SpringParams = spring_params.SpringParams;
pub const AnalyticSpring = spring_solver.AnalyticSpring;
pub const Spring2D = spring_nd.Spring2D;
pub const Spring3D = spring_nd.Spring3D;
pub const Spring4D = spring_nd.Spring4D;
pub const SpringColor = spring_nd.SpringColor;
pub const SpringTransform = spring_nd.SpringTransform;
pub const MotionPath = path_motion.MotionPath;
pub const TiltCard = tilt_card.TiltCard;
pub const HermiteSegment = easing.HermiteSegment;
pub const Tween = tween.Tween;
pub const Track = track.Track;
pub const Timeline = timeline.Timeline;
pub const VelocityTracker = velocity_tracker.VelocityTracker;
pub const InertiaState = inertia.InertiaState;
pub const Simulation = simulation.Simulation;
pub const SharedElementManager = shared_element.SharedElementManager;
pub const MotionTrace = trace.MotionTrace;
pub const MotionEngine = engine.MotionEngine;
pub const MotionPreferences = reduced_motion.MotionPreferences;
pub const PhaseClock = clock.PhaseClock;
pub const LayoutAnimator = layout_transition.LayoutAnimator;
pub const KeyframeTrack = keyframe.KeyframeTrack;
pub const GestureSpring = gesture_spring.GestureSpring;
pub const ParticleEmitter = particles.ParticleEmitter;
pub const Error = errors.Error;

test {
    @import("std").testing.refAllDecls(@This());
    _ = @import("test_suite.zig");
}
