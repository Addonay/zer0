#!/usr/bin/env python3
"""Mouse, keyboard, disabled buttons and resizing, in the real counter.

    zig build install examples && python3 scripts/verify_counter_x11.py
"""
from x11_app import App, dark, differ, ok, where

NUMBER = (214, 155, 370, 230)
LESS, MORE, RESET = (163, 271), (219, 271), (295, 271)

with App("counter", "Counter") as app:
    zero = app.picture(NUMBER)
    ok("the count is there", where(zero, dark))

    app.click(*RESET)
    ok("a disabled button does nothing", app.count("actions") == 0 and not differ(zero, app.picture(NUMBER)))

    app.click(*MORE)
    one = app.picture(NUMBER)
    ok("a click counts", app.count("actions") == 1 and differ(zero, one))
    app.click(*MORE)
    two = app.picture(NUMBER)
    ok("and another", app.count("actions") == 2 and differ(one, two))

    app.keys("space")
    three = app.picture(NUMBER)
    app.keys("Return")
    four = app.picture(NUMBER)
    ok("Space and Enter press what has the focus", app.count("actions") == 4 and differ(two, three) and differ(three, four))

    app.move(*MORE)
    app.down()
    app.move(40, 40)
    app.up()
    ok("letting go outside is no click", app.count("actions") == 4 and not differ(four, app.picture(NUMBER)))

    app.keys("shift+Tab", "space")
    ok("Shift+Tab goes back to the button before", not differ(three, app.picture(NUMBER)))

    app.keys("Tab", *["Return"] * 6)
    nine = where(app.picture(NUMBER), dark)
    app.keys("Return")
    ten = where(app.picture(NUMBER), dark)
    ok("10 takes more room than 9", ten[2] - ten[0] > nine[2] - nine[0] + 10, f"{nine} {ten}")

    app.xdo("windowsize", "--sync", app.window, 640, 460)
    app.settle()
    large = app.picture()
    moved = where(large.crop((294, 205, 450, 280)), dark)
    ok("a larger window keeps it in the middle", large.size == (640, 460) and moved == ten, f"{large.size} {moved} {ten}")

    app.xdo("windowsize", "--sync", app.window, 480, 360)
    app.settle()
    app.keys("Tab", "Return")
    ok("Reset can be used now", not differ(zero, app.picture(NUMBER)))
    ok("nothing is drawn while nothing happens", app.settle())
