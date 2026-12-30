"""A private Xvfb for the X11 checks."""
import os
import select
import subprocess


def start(screen="1024x768x24", timeout=20.0):
    """Start Xvfb on a free display. Returns (process, display) once it takes
    clients: Xvfb picks the number and writes it when it is ready, so nothing
    has to guess how long that takes on a busy machine. Without -noreset it
    starts over whenever its last client leaves, and an app that connects just
    then, between two calls of xdotool, is turned away."""
    r, w = os.pipe()
    proc = subprocess.Popen(
        ["Xvfb", "-displayfd", str(w), "-screen", "0", screen, "-nolisten", "tcp", "-noreset"],
        pass_fds=(w,), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    os.close(w)
    try:
        number = b""
        while not number.endswith(b"\n"):
            ready, _, _ = select.select([r], [], [], timeout)
            chunk = os.read(r, 32) if ready else b""
            if not chunk:
                proc.kill()
                proc.wait()
                raise RuntimeError("Xvfb did not start")
            number += chunk
    finally:
        os.close(r)
    return proc, ":" + number.decode().strip()
