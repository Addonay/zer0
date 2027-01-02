#!/usr/bin/env python3
"""Nothing is drawn when nothing changed, in a real window.

    zig build install examples && python3 scripts/verify_frames_x11.py
"""
from x11_app import App, differ, ok

with App("small", "Painting", "painting") as app:
    # On the paper, where each move runs a handler that does nothing.
    app.move(300, 300)
    app.settle()
    empty = app.picture()
    frames, actions = app.count("frames"), app.count("actions")
    for i in range(30):
        app.move(300 + i * 5, 300 + i * 2)
    app.settle()
    drawn = app.count("frames") - frames
    ok("moving over the paper draws nothing", drawn == 0, f"{drawn} frames")
    ok("but is heard", app.count("actions") > actions)

    app.move(200, 250)
    app.down()
    for i in range(10):
        app.move(200 + i * 12, 250 + i * 8)
    app.up()
    ok("a line is drawn", app.count("frames") > frames and differ(empty, app.picture()))

    before = app.picture()
    app.xdo("windowsize", app.window, 700, 560)
    app.settle()
    small = app.picture()
    ok("another size is drawn", small.size == (700, 560) and differ(before, small))

    # What a window above it hid, or its being away, leaves no holes.
    app.xdo("windowunmap", "--sync", app.window)
    app.xdo("windowmap", "--sync", app.window)
    app.settle()
    ok("it is whole when it comes back", not differ(small, app.picture()))
