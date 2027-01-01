title: Drawing by hand
summary: A canvas with paths, text and pictures, for whatever has no widget.
---
A `canvas` is given data and a function that draws it. The function sees only that data, so it is clear what the picture depends on.

{{demo canvas 300}}

`.alt` is what a screen reader says about it. `canvas.themed(.border)` is a colour of the theme, and after `canvas.viewBox(.{ .width = 720, .height = 344 })` you draw in units of your own, stretched over whatever size the canvas has.

When the data has a `pub fn measure(self: Data, width: ?f32) z.Size`, the canvas is as big as that says.

{{method canvas}}

## Drawing only what changed

Without more to go by, a canvas is painted each time something in the window changes. Give a large one a `.version`, a number the app changes whenever the picture would be another:

```zig
ui.canvas(.{
    .alt = "The map",
    .data = &self.map,
    .version = self.map.edits,
    .paint = Map.paint,
})
```

While it is the same, and so are the size and the theme, `.paint` is not called and what it drew before is used again. The picture then stays as it was even when the data is another, so count every change. `Window.stats` tells how often canvases were painted.

## What it can draw

{{methods Canvas}}

`path` starts a shape of your own:

{{methods canvas.zig:Path}}
{{options StrokeOptions}}

`canvas.measure` tells how much room words take:

{{options MeasureOptions}}

`push` moves, turns, scales or clips all that follows until `pop`:

```zig
canvas.push(.{ .at = .init(120, 80), .turn = 0.3 });
defer canvas.pop();
```

`fillWithHoles` leaves out what is inside a shape twice, such as the middle of a ring.

## Hearing the pointer

`.pointer` and `.keyboard` are as on a [box](handlers#the-pointer-and-the-keyboard). Places are in the canvas's own pixels, and a press keeps sending moves until it is let go, also outside.

{{demo drawing 340}}

`.onWheel` gets the wheel and two fingers on a touchpad. What is around the canvas does not scroll then, unless `.pass_on` is set.

## Taking text

Keys alone do not make text: accents, other keyboard layouts and input methods for Chinese or Japanese all need more. With `.typing` a canvas, or any box, gets the text itself while it has the focus. Enter, Backspace and the arrows are keys and go to `.keyboard`.

{{demo typing 300}}

Say where the caret is, and input methods open their list of words below it. `Window.measureText` tells how wide words are, with the same options as `canvas.text`, which is also how to find the letter that was clicked.

{{options design/ui.zig:Typing}}
{{options Composition}}
{{options TextDelete}}
{{options TextAround}}

## Shaders

`ui.material` is a box whose background a shader draws. The shader is a Zig file compiled for the graphics card. The numbers it reads are an `extern struct`, a multiple of 16 bytes long, which the app and the shader both import.

```zig
const spirv align(4) = @embedFile("sky.spv").*;

const sky = try app.registerMaterial(.{
    .fragment = &spirv,
    .uniform_size = @sizeOf(shader.Uniforms),
});

// in the view:
ui.material(.{
    .material = self.sky,
    .uniforms = .of(&shader.Uniforms{ .night = self.night }),
    .style = s.fill(),
})
```

In the repository, `examples/shaders/effects.zig` has what a shader needs to read its numbers and pictures and to write its colour, `addShader` in `build.zig` compiles one, and `examples/transitions.zig` is a small app around one. `zig build run-liquid-glass` shows what that can do.

{{method registerMaterial}}
{{method material}}
