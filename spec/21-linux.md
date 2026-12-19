# Linux host contract

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

Wayland is the first interactive target on the local KDE system. X11 is a separate acceptance target. Log the driver actually selected so an XWayland run cannot silently satisfy native Wayland coverage.

## Window lifetime

Represent requested logical size separately from configured size and drawable pixels. The host owns configure acknowledgment when using SDL. Recompute render scale from current drawable and logical geometry after changes. A minimized or zero-pixel surface suspends acquisition. Avoid depending on global coordinates or arbitrary top-level positioning on Wayland. Anchor in-window popovers locally and request native popup placement only where supported.

Use host-provided interactive move and resize facilities from the initiating gesture. Define hit regions for titlebar controls before background dragging. For fractional scaling snap shared boundaries in framebuffer space and keep pointer geometry in logical space. Invalidate glyph raster entries by scale without losing text selection.

## Desktop services

Integrate file chooser and URI opening through host services or portals where required. Handle asynchronous clipboard ownership and cancellation. Bridge composition through the active host input path, avoiding simultaneous independent IME providers. Implement AT-SPI semantic queries without blocking render on a client. Support system theme changes, reduced animation preferences and opaque fallback where blur protocols are absent.

## Matrix

KDE Wayland at 100/125/150/200%, mixed displays, X11 session, GPU validation enabled and a software Vulkan implementation for diagnostics. Test unplugging the active monitor, unmaximizing with a popup open, Alt+Tab during drag, IME candidate movement, input method restart, clipboard owner exit and a sleeping window while another animates. Capture physical dimensions, refresh feedback and host version for each run.

## Further design work

- [49 · An editable text pipeline that survives real input](49-text-engine.md)
- [43 · Device bring-up, frame leases and backend selection](43-device.md)
