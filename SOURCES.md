# Implementation sources

The upstream snapshots under .ref are excluded from builds. The following source and dependencies were deliberately adopted for the first native implementation.

| Source | Revision | Local use |
|---|---|---|
| [Wio](https://github.com/ypsvlq/wio/tree/f090e7e9129b64b8da7b940b949ff3695ff97b5) | f090e7e9129b64b8da7b940b949ff3695ff97b5 | Integrated source fork in `src/platform/wio`, including [license](src/platform/wio/LICENSE.txt). New package identity, Unix borrowed display and surface accessor, deadline-based timed waits, transparent/custom chrome extensions. No remote fork was published. |
| [ZUI](https://github.com/Addonay/zui/tree/008681f50985e37942816fd9e77a806922c421f2) | 008681f50985e37942816fd9e77a806922c421f2 | src/gpu plus src/renderer/vulkan.zig and src/platform/linux/dl.zig. Adapted diagnostics, validation environment name, acquisition timeout and deferral. Preserve [ZUI MIT](src/gpu/LICENSE-ZUI) and [Sokol notices](src/gpu/LICENSE). |
| [Zafi](https://github.com/Addonay/zafi/tree/fcc8d7e9db3a3c7962f472fe48aa0b64b5f116be) | 0.5.1 | Pinned Zig package for layout. |
| [Cozmic](https://github.com/Addonay/cozmic/tree/60f33b6259c4f76bcae2ea9335afb3835c8fc17d) | 0.3.0 | Pinned Zig package for Unicode handling. |
| [Wuffs](https://github.com/google/wuffs) | 0.4.0-alpha.13+4116.20261212 | Pure Zig port in [src/images](src/images/README.md). The C reference is preserved in commit `7f39bd9`. See the [MIT license](src/images/LICENSE-MIT). |

The Zig dependency pins follow the local ZUI build manifest for reproducibility. The sibling repositories are not build dependencies. The custom Afterglow shaders are separate from the imported GPU code.
