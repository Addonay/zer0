title: Motion
summary: Springs, entrances, throws and shared elements, all said on the box that moves.
---
You say where things are. How they get there is the `.motion` of a box or a button.

{{options behaviour.zig:Motion}}

For a change of colour or size in a [state](styling#states), such as under the pointer, `s.transition(.snappy)` is enough.

## Springs

`animate` makes a box follow its new opacity, place, scale, rotation and colours. Springs keep their speed when the target changes half way.

{{demo spring 260}}

{{options motion_spec.zig:Animate}}

The curve is `.default`, `.snappy`, `.gentle`, `.bouncy` or `.quick`, or one of your own: `.{ .spring = .{ .response_ms = 500, .bounce = 0.3 } }` or `.{ .tween = .{ .duration_ms = 200, .ease = .out_cubic } }`.

When a box moves because the *layout* changed, `.layout = .snappy` makes it glide there. The [grid](layout#grid) does that.

## Coming and going

`enter` is where a box starts from when it is first shown, `exit` where it goes when it is left out of the view.

{{demo enter_exit 260}}

{{options view.zig:Enter}}
{{options motion_spec.zig:Exit}}

## From one view to the next

Give two boxes in two views the same `shared` name, and the second flies out of the place of the first.

{{demo shared 280}}

## Throwing

`drag` lets a box follow the pointer. Let go, and it lands on the stop the throw was headed for. The arrow keys step between stops, and `.onSettle` is told where it came to rest.

{{demo drag 240}}

{{options motion_spec.zig:Drag}}

## Without end

`loop` keeps a value moving while the box is shown.

{{demo loop 240}}

{{options motion_spec.zig:Loop}}

## With the scrolling

`scroll` ties a value to how far the area around the box has scrolled, for headers that shrink and pictures that lag behind.

{{options motion_spec.zig:ScrollLink}}

## Particles

`window.burst(.confetti, 90)` sends off a handful at once. `rate` keeps them coming.

{{demo particles 260}}

{{options ParticlesOptions}}

## From a handler

What is not a matter of state, such as a shake after a wrong password, is played on the [window](windows#the-window) by key: `animate`, `release` and `play`.

{{options services.zig:Step}}

## Less of it

When the desktop asks for less motion, zer0 follows: boxes go to their new place at once and loops stand still. Nothing in the app has to change.
