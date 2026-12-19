# Membership · designing the first memorable interaction

This is the visual acceptance test for the library. The goal is to make a restrained interface with one complex, delightful object. The example should reveal whether the API makes art direction easy to change after the engine is written.

## What the reference actually does

In [Zeron's wall](../.ref/zgx/ui/ds/card_wall.luau) a column repeats its members twice and moves by one cycle of their combined height. A time offset derived from an epoch lets an entering column resume its phase. Hover pauses the drift. Delayed lift and settle callbacks check a counter before continuing. The [member card](../.ref/zgx/ui/ds/member_card.luau) treats the artwork, light and pointer behavior separately. The [motion preference](../.ref/zgx/ui/ds/motion.luau) combines an application setting with platform preference.

The reusable abstraction is a **continuous phase, interruptible local interaction and separately composited art**. A hard-coded wall widget would make only this demo easy. We want the same building blocks to handle an album browser, project picker or tab preview.

## Art direction for an original demo

The proposed demo is called *Night Garden*. Use original botanical print illustrations on richly colored stock, small edition numbers, an embossed outline and one specular accent. The left side uses a warm neutral surface, an ample display heading, a short description and one primary action. A quiet secondary action offers a local preview. Avoid filling the rest of the window with dashboard panels, gradient badges or more animation.

At 1120 × 740 reserve about 48 logical units for top-level chrome. Place the text column on an optical center slightly above the remaining midpoint. Target 400 units of text width, 20–28 units of space before actions and a primary action height of at least 44. Keep the illustrated strip asymmetric and let part of it leave the right edge. Clip the decorative lane, never the actual action buttons.

At 800 units move from a second decorative strip to a single strip. Below the content's true minimum, switch to a compact still above the heading or omit the art. Breakpoints are suggestions. Test the layout against the measured translated heading and system text scale before using fixed numbers. Never shrink text to rescue illustration space.

## Proposed composition

```zig
const Action = union(enum) {
    preview,
    choose: EditionId,
    continue_setup,
    back,
    retry_art: EditionId,
};

fn welcome(v: *z.View(Action), m: Welcome) !void {
    const root = try v.overlay(.welcome, .{
        .background = .{ .cell = m.palette.background },
        .clip = .bounds,
    });
    const body = try root.row(.body, .{
        .align = .center,
        .gap = .{ .px = 56 },
    });
    const copy = try body.column(.copy, .{
        .max_width = .{ .px = 400 },
        .gap = .{ .px = 16 },
    });
    try copy.heading(.title, "Find your edition", .{ .level = 1 });
    try copy.label(.subtitle, "Choose the print that travels with your workspace.", .{});
    try copy.button(.start, .{ .label = "Choose a print", .activate = .preview });
    try copy.button(.skip, .{
        .label = "Continue without a print",
        .variant = .quiet,
        .activate = .continue_setup,
    });
    if (v.read(m.show_lane)) {
        try cardLane(body, m);
    }
}
```

The structural dependency is the presence of the lane. Pointer, phase and animated opacity are intentionally absent from the root's tracked reads. Action labels express outcomes. Every action can be reached without moving a pointer over art.

## Continuous motion as a value

```zig
const phase = try scope.phase(.drift, .{
    .period = .seconds(104),
    .clock = .visible_time,
    .pause_when = paused,
    .reduce_motion = .freeze,
});
const offset = try scope.map(.offset, phase, distance, Drift.position);
const lane = try parent.layer(.lane, .{
    .translate_y = .{ .track = offset },
    .clip = .bounds,
});
```

Maintain elapsed active time separately from wall time. Let h be the rendered card height, s the gap and n the number of distinct cards. Distance D=n(h+s). Position is −D times the fractional active phase. A card occurrence at ordinal i has y=origin+i(h+s)+position. Generate enough occurrences to cover the viewport and an overscan margin. For a short list on a tall monitor, blindly duplicating twice can still leave a hole.

On hover freeze active time. Moving between occurrences inside the lane must not trigger one frame of unwanted drift. Represent pause reasons as a set containing hover, keyboard interaction, window occlusion, explicit pause and reduced motion. Clearing one reason cannot resume the timeline while another remains. When a card changes height, preserve the selected card's on-screen anchor and derive a new phase modulo the updated distance.

The decorative loop exposes no duplicated options to assistive technology. A separate logical list exposes each selectable edition once. A repeated occurrence uses a visual key containing edition ID and cycle occurrence. A shared transition uses only the selected occurrence.

## Local card behavior

```zig
const handle = try parent.interaction(.plane, .{
    .hit_shape = .{ .rounded = 22 },
    .track_local_pointer = true,
    .focusable = true,
});
const target = try handle.normalizedPointer(.{
    .origin = .center,
    .range = .signed_unit,
    .outside = .return_to_origin,
});
const face = try scope.spring(.face, target, .{
    .mass = 1, .stiffness = 220, .damping = 28,
});
const depth = try scope.spring(.depth, target, .{
    .mass = 1, .stiffness = 160, .damping = 22,
});
const plane = try handle.layer(.artwork, .{
    .perspective = .{ .distance = 950, .anchor = .center },
    .tilt = .{ .track = face, .limit_degrees = 12 },
    .clip = .{ .rounded = 22 },
});
for (art.planes) |p| {
    try plane.image(z.Key.item(p.id), p.texture, .{
        .fit = .cover,
        .offset = depth.scaled(p.travel),
    });
}
try plane.material(.foil, materials.foil.bind(.{
    .mask = art.foil_mask,
    .light = face,
    .strength = .{ .fixed = 0.36 },
}));
try plane.label(.serial, art.edition_text, .{ .style = .caption });
```

The stationary interaction rectangle defines pointer coordinates. Using the moving plane to define its own input creates feedback near the edge. The plane itself may provide the stricter hit test for a click, but hover hysteresis stays in the stationary container. Keep decorative layers pointer-transparent. When no art has decoded yet, reserve the same geometry and use a solid print silhouette.

At maximum displacement a depth layer moving 12 logical units requires at least 12 units of bleed on each relevant edge plus filter support. Test all four corners. Clamp or crop illustration content intentionally. Do not hide exposed transparent seams with additional blur.

## Choreography

| Phase | Start condition | Destination | Interrupt behavior |
|---|---|---|---|
| Enter | first usable scene | reveal copy and settle art | action becomes usable immediately |
| Drift | art ready and visible | continuous offset | pause without resetting phase |
| Inspect | pointer enters or keyboard selects | stop wall, lift selected print | newer selection cancels delayed glint |
| Choose | activation | fly selected card into detail slot | second action either reverses or is idempotent |
| Confirm | destination mounted | return focus to primary control | stale completion cannot steal focus |
| Back | request from detail | return to live or reconstructed occurrence | crossfade if original no longer exists |

The wall should feel alive in peripheral vision. Its long period is compatible with high refresh presentation but conflicts with a strict idle benchmark. Run the idle benchmark with a still scene. In the animated demo record wake rate, reduced-motion behavior and behavior when the window is covered.

## Reference captures for review

Capture the first usable scene with no images yet, steady state at phase 0.37, the exact frame before and after wrap, full tilt at the upper right, a reversal 80 ms into transfer, a 200% text configuration and a narrow reduced-motion version. Record the local pointer, evaluated track values, pass list and fallback flags with each. If the screenshot is beautiful only when input is disabled, the experiment has failed.
