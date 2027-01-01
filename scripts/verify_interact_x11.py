#!/usr/bin/env python3
"""Lists in lists, focus that scrolls into view, and dragging, in the real app.

    zig build install examples && python3 scripts/verify_interact_x11.py
"""
from x11_app import App, differ, ok, primary, where

LIST = (20, 85, 492, 390)
PICKED, CLICKS, DRAGGED = (40, 35, 190, 75), (200, 35, 310, 75), (330, 35, 460, 75)
TRACK = (22, 408, 498, 458)
ITEM = (239, 112)

with App("interact", "Scroll and drag") as app:
    def handle():
        """The middle of the handle below the list."""
        box = where(app.picture(TRACK), lambda r, g, b: b > 180 and r < 170 and b > r + 60)
        return (box[0] + box[2]) // 2 + TRACK[0]

    def ring():
        """The ring around an item, at the left edge of the list."""
        return where(app.picture((20, 85, 32, 390)), primary, 20)

    start, y = handle(), 433
    before = None
    for stop in range(1, 14):
        app.keys("Tab")
        now = app.picture(LIST)
        ok(f"Tab {stop} shows where the focus is", where(now, primary) and (not before or differ(before, now)))
        before = now
    ok("the list scrolled to it", app.count("scrolls") > 0)

    app.keys(*["shift+Tab"] * 8)
    nothing = app.picture(PICKED)
    app.keys("Return")
    ok("Enter picks Item 5", app.count("actions") == 1 and differ(nothing, app.picture(PICKED)))

    app.keys(*["shift+Tab"] * 4)
    app.wheel(239, 200, 8)
    ok("the wheel scrolls the focus out of view", not ring())
    app.keys("Return")
    ok("Enter then only brings it back", app.count("actions") == 1 and ring())
    app.keys("Return")
    ok("and the next Enter picks it", app.count("actions") == 2)
    app.click(*ITEM)
    ok("a click meets what is shown", app.count("actions") == 3)

    none = app.picture(CLICKS)
    app.click(start, y)
    ok("a click on the handle is no drag", differ(none, app.picture(CLICKS)) and abs(handle() - start) <= 1)

    def drag(distance):
        app.move(start_at, y)
        app.down()
        app.move(start_at + distance // 2, y)
        app.move(start_at + distance, y)

    clicked, start_at = app.picture(CLICKS), start
    drag(60)
    app.up()
    there = handle()
    ok("a drag moves it", abs(there - start - 60) <= 3, f"{start} {there}")
    ok("and is no click", not differ(clicked, app.picture(CLICKS)))

    start_at = there
    drag(-50)
    app.xdo("key", "Escape")
    app.up()
    ok("Escape puts it back", app.process.poll() is None and abs(handle() - there) <= 1, f"{there} {handle()}")

    app.move(there, y)
    app.down()
    app.xdo("mousemove", 20, 20)
    app.up()
    ok("leaving the window does not click", not differ(clicked, app.picture(CLICKS)))
    ok("nor does it jump away", handle() > start - 125)
    ok("nothing is drawn while nothing happens", app.settle())
