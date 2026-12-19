# macOS host contract

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

AppKit owns main-thread window lifetime and responder integration. A private native adapter may expose narrow Objective-C entry points. Pair autorelease pools with host turns and worker tasks that touch Cocoa. A callback that can reenter the run loop queues changes instead of mutating an active commit.

## Drawing

Use Metal through the initial GPU adapter. Track content bounds in points, backing pixels and safe titlebar insets independently. On display migration renegotiate scale, format and pacing. Acquire drawables late. Treat unavailability as backpressure. Do not pin drawables in cached layers or keep rendering a fully occluded window.

## Native behavior

Expose standard edit actions through the responder chain, preserve Command shortcuts, menu validation, marked text and candidate rectangle queries. Keep selection offsets compatible with UTF-16 ranges. Respect system scroll direction, trackpad phases and momentum. Use native traffic light hit regions and focus restoration after sheets. Support accessibility actions through stable NSAccessibility elements, including custom drawn controls.

## Tests requiring a Mac

Run Apple Silicon hardware at standard and Retina scales. Exercise fullscreen transition, moving between displays, menu tracking while an animation runs, VoiceOver reading order, Japanese composition with multiple selections of candidates and reduced transparency. Capture Metal validation errors and time to first visible content separately from time to first GPU presentation. Confirm bundle resource lookup from Finder and after relocating the app. A cross-compiled executable alone passes none of these runtime gates.

## Further design work

- [49 · An editable text pipeline that survives real input](49-text-engine.md)
- [43 · Device bring-up, frame leases and backend selection](43-device.md)
