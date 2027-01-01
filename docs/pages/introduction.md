title: Introduction
summary: What zer0 is, what works today and what does not.
---
zer0 is a library for native desktop apps, written in Zig. An app is a struct. Its `view` says what the window looks like for the values in it, as a tree of plain Zig structs; zer0 keeps the parts that did not change, lays them out, and draws them on the GPU. It brings the widgets, the text, the animation, accessibility and the window itself.

{{demo counter 260}}

What you see on the left is that program. Every example on this site is a file in `docs/demos`, shown whole and compiled to WebAssembly, so the code beside a preview is the code that is running. Click into one and the keyboard works too.

## What works today

- It runs on **Linux**, on Wayland and X11, with a Vulkan 1.3 driver. Windows and macOS are planned.
- It needs **Zig 0.17.1**.
- The web build is how these pages work. It is not a target for apps yet: it has no background threads, files, custom shaders or colour bitmap fonts.

## Where to go

- [Your first app](first-app) sets up a project and explains the program above.
- [State](state) is about what an app keeps, and when its view runs.
- [Layout](layout) and [styling](styling) cover how things are placed and how they look.
- [All widgets](widgets) has one page for each, with its options.
- `zig build docs-inline` in the repository opens the reference for every public declaration.
