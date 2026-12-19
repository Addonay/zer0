# A motion language for interruption, sequencing and gestures

This chapter specifies how a developer describes intent. [Chapter 18](18-springs.md) defines the numerical solver. [Chapter 28](28-motion-review.md) defines how to catch visible discontinuities.

## Four distinct tools

| Tool | Best use | Clock | Cancellation |
|---|---|---|---|
| Derived presentation value | follow a drag or scroll progress | upstream samples | detach input |
| Destination track | expand, press, hover, rearrange | elapsed since last change | retarget from presentation |
| Timeline | deliberate staged reveal | local active time | named sequence policy |
| Simulation | linked inertial objects | fixed step with interpolation | end interaction or suspend |

Avoid treating every animation as an imperative sequence of frame callbacks. A property should be able to express the desired destination even when the surface is hidden or no frame can currently be submitted.

## Perceptual controls

[Apple's spring presentation](https://developer.apple.com/videos/play/wwdc2023/10158/) motivates controls that map to a designer's intuition. [Rune's conversion functions](../.ref/rune/crates/rune-motion/src/spring.rs) show why the name of a duration is important. Offer physical and perceptual constructors, with an inspector showing both forms.

```zig
const tap = z.Spring.response(.ms(190), .{ .bounce = 0.04 });
const panel = z.Spring.physical(.{
    .mass = 1, .stiffness = 320, .damping = 28,
});
const visible = try scope.transition(.visibility, model.open, .{
    .enter = .{ .spring = panel },
    .leave = .{ .tween = .{ .duration = .ms(140), .ease = .in_cubic } },
    .on_reverse = .preserve_velocity,
    .reduce_motion = .instant,
});
```

For the response constructor choose angular frequency 2π/response_seconds. Let damping ratio be 1−bounce for nonnegative bounce and 1/(1+bounce) for negative bounce. Restrict bounce to the open interval (−1,1) and require finite positive time. With unit mass, k=ω² and c=2ζω. Document that response is not a guaranteed completion deadline. An undamped physical oscillator needs an explicit lifetime.

A fixed easing curve generally cannot preserve arbitrary incoming velocity. If a transition asks for continuity while changing from spring to tween, substitute a velocity-aware Hermite segment or continue with a spring. Expose that choice explicitly. If bounded alpha cannot both preserve a large outgoing velocity and remain within range, clamp the rendered alpha, report the constrained case and avoid applying the clamp to unrelated transform channels.

## Timeline authoring

```zig
var intro = try scope.timeline(.intro, .{ .replay = .once_per_mount });
const shown = try intro.at(.zero, .{
    .fade = .{ .target = heading, .to = 1, .duration = .ms(220) },
});
for (cards, 0..) |card, i| {
    const at = shown.start.plus(.ms(45 * i));
    _ = try intro.at(at, .{
        .spring_to = .{ .target = card.y, .value = 0, .curve = panel },
    });
}
try intro.on(.finished, .intro_finished);
```

A timeline is a graph of start conditions. Absolute offsets, dependencies on start and dependencies on completion have different behavior when a spring settles early. Reject cycles and an unbounded predecessor for a required completion. A delayed track captures the owner's generation and the sequence attempt. Restarting the sequence invalidates all old delayed events. A skip moves the logical state forward once, even if no frame was rendered.

Interaction is not gated on a decorative completion. A primary action should work during a reveal. A business operation such as saving must be initiated by an action, never by animation completion alone.

## Shared visual identity

[Compose shared elements](https://developer.android.com/develop/ui/compose/animation/shared-elements) and [same-document view transitions](https://developer.chrome.com/docs/web-platform/view-transitions/same-document) offer contrasting useful approaches. A live shared object preserves evolving content. A captured outgoing picture makes disposal and divergent trees easier. Offer both under one explicit ownership model.

```zig
const transition = try tx.transfer(.{
    .key = .{ .edition = selected_id },
    .source = clicked_occurrence,
    .destination = .detail_hero,
    .representation = .live_art_with_text_crossfade,
    .clip = .interpolate_rounded,
    .when_missing = .crossfade,
});
try tx.navigate(.{ .detail = selected_id }, .{ .transition = transition });
```

At publication capture the source pose and obtain the destination pose in a common coordinate space. Lift the visual into an overlay with its own clip. Hide the normal source and destination paint but retain destination layout. Transfer semantic ownership once and retire outgoing actions. A text size change crossfades independently shaped runs. A live image maintains the same resource handle unless explicitly upgraded.

When interrupted, start at the actual sampled overlay transform. If the source scrolled away, resolve an offscreen placeholder only within a declared budget. If a destination is missing, execute the fallback once. If the window closes, release pins without delivering success into a dead owner.

## Gesture handoff

```zig
const drag = try sheet.drag(.vertical, .{
    .handle = .grabber,
    .bounds = .{ .min = 0, .max = travel },
    .outside = .{ .rubber_band = 80 },
});
try drag.releaseTo(.{
    .stops = &.{ 0, travel * 0.45, travel },
    .projection = .{ .decay_per_second = 5.5 },
    .spring = panel,
});
```

A captured pointer owns position, not permanent state. On release estimate velocity from timestamped movement, project the destination, select a snap point and initialize the spring from the sampled pose. If the window resizes, map the hand's local anchor into new coordinates. If the pointer is cancelled avoid treating cancellation as an intentional dismissal. A keyboard action can choose each stop directly.

## Modern extension worth proving

Animate layout dependencies selectively. A collapsed inspector can reflow a neighboring code pane at reduced cadence while a visual divider follows the pointer at display rate. This is acceptable only when selection and hit maps remain coherent. It is an opt-in preview mode. Compare live reflow, guide-only and reduced-cadence modes under the same input log. Record the maximum time between pointer and corresponding text layout. Never silently lower precision in a text editing session.
