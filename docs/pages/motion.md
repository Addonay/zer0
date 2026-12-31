title: Motion
summary: Springs, entrances, throws and shared elements, all set on the node that moves.
---
You say where things are. How they get there is an option on the node.

## Springs

`animate` makes a node follow its new opacity, place, scale, rotation and colours. Springs keep their speed when the target changes half way.

{{demo spring 260}}

{{options motion_spec.zig:Animate}}

The curve is `.default`, `.snappy`, `.gentle`, `.bouncy` or `.quick`, or one of your own: `.{ .spring = .{ .response_ms = 500, .bounce = 0.3 } }` or `.{ .tween = .{ .duration_ms = 200, .ease = .out_cubic } }`.

When a node moves because the *layout* changed, `.animate_layout = .snappy` makes it glide there. The [grid](layout#grid) does that.

## Coming and going

`enter` is where a node starts from when it is first shown, `exit` where it goes when it is removed.

{{demo enter_exit 260}}

{{options view.zig:Enter}}
{{options motion_spec.zig:Exit}}

## From one view to the next

Give two nodes in two views the same `transition_key`, and the second flies out of the place of the first.

{{demo shared 280}}

## Throwing

`drag` lets a node follow the pointer. Let go, and it lands on the stop the throw was headed for. The arrow keys step between stops.

{{demo drag 240}}

{{options motion_spec.zig:Drag}}

## Without end

`loop` keeps a value moving while the node is shown.

{{demo loop 240}}

{{options motion_spec.zig:Loop}}

## Particles

{{demo particles 260}}

{{options motion_spec.zig:Particles}}

## Less of it

When the desktop asks for less motion, zer0 follows: nodes go to their new place at once and loops stand still. Nothing in the app has to change.
