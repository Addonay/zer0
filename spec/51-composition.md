# Larger applications, modules and composition boundaries

The library should scale from a one-file utility to a workspace with several windows, extension panels and independent document services. A typed feature should know which capabilities it needs. It should not require the entire application as a generic type argument.

## Ownership example

```text
Application
  Documents       shared text snapshots, save queues and conflict state
  Projects        index and search services
  Preferences     theme, locale and shortcut bindings
  Window A
    Workspace     navigation, panels, active tab
    Tab 18        document 7, private cursor and viewport
    Overlay       palette attempt 3
  Window B
    Workspace
    Tab 2         document 7, different cursor and viewport
```

Two windows may display the same text without sharing selection. A document can be dirty without a visible tab. Closing the last view asks the application what to do with outstanding saves. The UI runtime should not implicitly discard document data when an element disappears.

## Passing capabilities

```zig
const EditorPorts = struct {
    document: DocumentHandle,
    commands: z.Sink(EditorCommand),
    language: LanguageService,
    palette: z.Read(EditorPalette),
};

fn tabView(v: *z.View(TabAction), props: TabProps) !void {
    const editor = try v.child(.editor, EditorCommand, wrapEditor);
    try Editor.view(editor, .{
        .document = props.document,
        .commands = editor.sink(),
        .language = props.language,
        .palette = props.editor_palette,
    });
}
```

A sink is a generational route that can enqueue a typed action. It is not a pointer to the current stack frame. Background producers obtain a separate sending endpoint requiring transferable owned payloads. Cross-window operations go through the application service. Feature tests substitute a recording sink and a frozen document.

Inherit presentation context such as locale, density, contrast and font scale by subtree. Require explicit capabilities for document mutation, file access and network activity. Services in the environment should not turn a view into a hidden service locator. Access to a theme key records the specific token revision, not the entire application state.

## Style cascade with bounded cost

```zig
const editor_theme = try design.extend(.{
    .surface = .{ .rgb = 0x17191d },
    .foreground = .{ .rgb = 0xe8eaf0 },
    .accent = .{ .rgb = 0x9fbaff },
    .density = .compact,
});
const region = try v.theme(.workbench, editor_theme);
try region.panel(.sidebar, .{
    .fill = .{ .token = .surface },
    .border = .{ .token = .subtle_border },
});
```

Resolve a finite token graph at theme publication. A token can depend on another token, an explicit color operation or a preference. Detect cycles before installing. Track whether each value affects metrics, paint, material parameters or semantics. A per-frame hue transition should update a palette block without rebuilding each row. A density change must remeasure affected controls. Text selection and focus indicators remain legible throughout the transition, including intermediate colors.

## Custom paint without losing application behavior

```zig
try v.canvas(.waveform, .{
    .source = model.peak_tiles,
    .measure = Waveform.measure,
    .record = Waveform.paint,
    .hit = Waveform.hit,
    .semantics = Waveform.describe,
    .actions = Waveform.route,
});

fn paint(p: *z.Paint, data: Waveform.Data) !void {
    const range = data.viewport.sampleRange(p.clipBounds());
    const tile = try data.peaks.forRange(range, p.scale());
    try p.path(tile.envelope, .{ .fill = .accent });
    try p.line(data.playhead, .{ .width = .device_pixels(1) });
}
```

The paint callback sees immutable prepared data. A missing tile yields a placeholder and a separate request declaration. No blocking decode or IO occurs inside recording. A production playhead should be a separate transform-bound child so moving it does not rerecord the waveform. Hit testing returns stable logical ranges. The semantic representation can expose a seekable value and commands without a child per audio sample.

## Embedding and extension boundary

An embedded surface receives logical extent, physical scale, an input mapping, a host timestamp and target capabilities. The embedder retains the event loop. Zer0 reports the next deadline or no work. The embedder must report submission or abandonment and arrange a wake when a worker posts. Input, rendering and accessibility ownership must agree even inside another engine.

An optional binary extension interface needs an explicit ABI version, sized descriptors, allocator callbacks and an unload protocol. Never expose Zig slices, error unions or function closures across an unspecified binary boundary. Keep source-level packages the first extension mechanism. A declarative external document may request a known component and properties, but cannot invoke arbitrary shaders or native callbacks.

## Module-level acceptance

Load two separate themes in two windows pointed at the same document. Compose text in one while scrolling in the other. Close the first during an asynchronous save and reopen its document in a different tab. Verify the shared document revision, independent view state, one save, no surviving stale input target, and no style mutation outside the intended subtree.
