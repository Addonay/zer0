# Windows host contract

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

Declare per-monitor DPI awareness before creating a window. Use the host abstraction as the primary source of scale and resize events. A native hook must not process the same DPI change twice. Track client extent separately from nonclient decoration metrics. Route custom titlebar hit testing around resize borders, system controls and snap behavior.

## Rendering and messages

Exercise the SDL D3D12 backend first. Retire old surface references before buffer replacement. Avoid waiting for a hidden swapchain from the message pump. Treat device removal as a new device epoch. Capture removal diagnostics where available. On interactive resize continue to service input and schedule a final full-resolution frame when resizing ends.

## Text, accessibility and integration

Keep UTF-16 conversion in one adapter. Buffer incomplete surrogate pairs where native messages require it. Ensure key handling, text services and character messages cannot independently insert the same committed text. Validate candidate positioning via the active IME integration. UI Automation providers read a committed snapshot and enqueue actions against stable IDs. Handle COM lifetime and callback reentrancy explicitly.

## Native acceptance

Run on actual Windows hardware at 100/125/150/200%, mixed DPI and display hotplug. Test Alt menu activation, keyboard navigation, high contrast, Narrator, clipboard containing non-BMP text, file drops with long Unicode paths, window snapping and GPU device recreation. Record DLLs and shader compiler requirements on a clean installation. Verify no build-machine path is needed when launched outside a developer shell.

## Further design work

- [49 · An editable text pipeline that survives real input](49-text-engine.md)
- [43 · Device bring-up, frame leases and backend selection](43-device.md)
