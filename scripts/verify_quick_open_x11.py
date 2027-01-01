#!/usr/bin/env python3
"""Typing, a long list, and the command palette, in the real quick-open app.

    zig build install examples && python3 scripts/verify_quick_open_x11.py
"""
from x11_app import App, differ, ok, where

LIST = (24, 72, 454, 498)
DETAILS = (482, 70, 758, 498)


def selected(r, g, b):
    """The blue tint behind the selected row."""
    return b > 235 and r < 232 and b > r + 10


with App("quick-open", "Quick open") as app:
    def row():
        """Where the selected row is in the list, from its top."""
        box = where(app.picture(LIST), selected, 2000)
        return box and box[1]

    def look():
        """Without the mouse over anything."""
        app.move(770, 515)
        app.settle()
        return app.picture()

    first = look()
    ok("the first file is selected", row() is not None and row() < 20, row())

    app.keys(*["Down"] * 20, "Return")
    ok("the arrow keys go on past the edge, and the list follows", row() is not None and row() > 300, row())
    ok("Enter opens it", differ(first.crop(DETAILS), app.picture(DETAILS)))
    ok("by scrolling no more than it must", 0 < app.count("reveals"))
    app.keys(*["Up"] * 20)
    ok("and back to the top", row() is not None and row() < 20, row())

    app.wheel(200, 250, 15)
    ok("the wheel leaves the selection behind", row() is None, row())
    app.type("part_49")
    found = look()
    ok("typing shows the first one found", row() is not None and row() < 20, row())
    app.type("zzz")
    ok("nothing found", row() is None and differ(found, look()))
    app.keys("BackSpace", "BackSpace", "BackSpace")
    ok("taking it back finds them again", not differ(found.crop(LIST), look().crop(LIST)))

    app.keys("ctrl+shift+p")
    ok("Ctrl+Shift+P lists the commands", differ(found, look()))
    app.type("turn")
    app.keys("Return")
    around = look()
    ok("one of them turns the list around", differ(found.crop(LIST), around.crop(LIST)) and row() is not None)

    app.keys("ctrl+shift+p", "Escape")
    ok("Escape closes only the palette", app.process.poll() is None and not differ(around.crop(LIST), look().crop(LIST)))

    app.keys("ctrl+shift+p")
    app.click(595, 38)
    ok("a click next to it closes it and presses nothing", not differ(around.crop(DETAILS), look().crop(DETAILS)))

    app.xdo("windowsize", "--sync", app.window, 860, 580)
    ok("nothing is drawn while nothing happens", app.settle())
    ok("the window can be larger", app.picture().size == (860, 580))
