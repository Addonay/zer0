# Implementation sources

The upstream snapshots under .ref are excluded from builds. The following source and dependencies were deliberately adopted for the first native implementation.

| Source | Revision | Local use |
|---|---|---|
| [gpu](https://github.com/Addonay/gpu/releases/tag/v0.1.0) | 0.1.0 | Standalone Zig GPU/SPIR-V package extracted from the earlier ZUI/Sokol-derived `src/gpu` module; provides multi-backend GPU abstractions, Vulkan swapchain presentation, SPIR-V tooling, and `addZigShaderImport` native Zig-to-SPIR-V shader compilation. |
| [Zafi](https://github.com/Addonay/zafi/tree/97ee0f0853882ad1b8565afffbdb86249b137e03) | 0.6.2 | Pinned Zig package for layout. |
| [Cozmic](https://github.com/Addonay/cozmic/tree/60f33b6259c4f76bcae2ea9335afb3835c8fc17d) | 0.3.0 | Pinned Zig package for Unicode handling. |
| [wuffz](https://github.com/Addonay/wuffz) | 0.1.0 | Zig package for image decoding, a port of [Wuffs](https://github.com/google/wuffs). It was `src/images` here until 0.8.0; the C reference is in commit `7f39bd9`. MIT. |
| [zvg](https://github.com/Addonay/zvg) | 0.1.1 | Zig package that reads and draws SVG files, a port of [resvg](https://github.com/linebender/resvg). |
| [Roboto](https://github.com/googlefonts/roboto-2) | 2.138 | `src/tests/fonts/Roboto-Regular.ttf`, used only by the pixel goldens so they do not depend on installed fonts. Apache License 2.0. |
| [Lilex](https://github.com/mishamyrt/Lilex) | as in GPUI's examples | `examples/small/assets/Lilex-Regular.ttf`, used by the typography example. SIL Open Font License 1.1, in `Lilex-OFL.txt` beside it. |

The subjects of `examples/small` follow the examples of GPUI and its Zig port ZUI (Apache License 2.0 and MIT). The code is written for zer0 and the pictures were made for it.

The Zig dependency pins follow the local ZUI build manifest for reproducibility. The sibling repositories are not build dependencies. The custom Afterglow shaders are separate from the imported GPU code.
