/* A foreign X client for scripts/verify_os_x11.sh: plays the parts a window
 * manager or another application would.
 *
 *   verify_os_x11_client drop  WIN X Y   XDND v5 drag of a text/uri-list to
 *                                        window coordinates X,Y (moves once by
 *                                        +5,+5), drop, serve the selection
 *   verify_os_x11_client leave WIN X Y   the same drag, then XdndLeave
 *   verify_os_x11_client close WIN       WM_DELETE_WINDOW
 *   verify_os_x11_client ping  WIN       _NET_WM_PING, wait for the reply
 *   verify_os_x11_client target ACTION  a 200x200 XDND target at 600,0 that
 *                                        answers copy, move or none, reads
 *                                        text/uri-list and exits after one drop
 *                                        or leave
 *   verify_os_x11_client cursor WIN      print size, hot spot and first pixel
 *                                        of the pointer image on screen
 *   verify_os_x11_client hog   MS        own CLIPBOARD and never answer for MS
 *                                        milliseconds
 *   verify_os_x11_client compositor MS   claim to be a compositor that blurs for
 *                                        MS milliseconds
 *   verify_os_x11_client shape WIN       print the rows of a window's shape
 *   verify_os_x11_client wm    MS        a stand-in EWMH window manager for MS
 *                                        milliseconds: claims _NET_SUPPORTING_WM_CHECK,
 *                                        applies _NET_WM_STATE requests to the
 *                                        window's property and prints every
 *                                        client message sent to the root
 */
#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/shape.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const char *uris = "file:///tmp/zer0%20drop.txt\r\nfile:///etc/hosts\r\n";
static Display *d;

static Atom atom(const char *name) { return XInternAtom(d, name, False); }

static void send_msg(Window dest, Window win, Atom type, long l0, long l1, long l2, long l3, long l4, long mask) {
    XEvent e;
    memset(&e, 0, sizeof e);
    e.xclient.type = ClientMessage;
    e.xclient.window = win;
    e.xclient.message_type = type;
    e.xclient.format = 32;
    e.xclient.data.l[0] = l0;
    e.xclient.data.l[1] = l1;
    e.xclient.data.l[2] = l2;
    e.xclient.data.l[3] = l3;
    e.xclient.data.l[4] = l4;
    XSendEvent(d, dest, False, mask, &e);
    /* Not XFlush: the server may drop what it has not read when we exit. */
    XSync(d, False);
}

/* Wait up to 2 s for a client message of `type`, serving selection requests. */
static int wait_for(Atom type, XEvent *out) {
    for (int spins = 0; spins < 400; spins++) {
        while (XPending(d)) {
            XEvent e;
            XNextEvent(d, &e);
            if (e.type == SelectionRequest) {
                XSelectionRequestEvent *r = &e.xselectionrequest;
                XEvent n;
                memset(&n, 0, sizeof n);
                n.xselection.type = SelectionNotify;
                n.xselection.requestor = r->requestor;
                n.xselection.selection = r->selection;
                n.xselection.target = r->target;
                n.xselection.time = r->time;
                n.xselection.property = r->property;
                XChangeProperty(d, r->requestor, r->property, r->target, 8, PropModeReplace, (const unsigned char *)uris, (int)strlen(uris));
                XSendEvent(d, r->requestor, False, NoEventMask, &n);
                XFlush(d);
                printf("served %s\n", XGetAtomName(d, r->target));
            } else if (e.type == ClientMessage && e.xclient.message_type == type) {
                *out = e;
                return 1;
            }
        }
        struct timespec ts = {0, 5000000};
        nanosleep(&ts, NULL);
    }
    return 0;
}

static int drag(Window target, int x, int y, int do_drop) {
    Window root = DefaultRootWindow(d), child;
    Window src = XCreateSimpleWindow(d, root, 0, 0, 1, 1, 0, 0, 0);
    Atom copy = atom("XdndActionCopy");
    XSetSelectionOwner(d, atom("XdndSelection"), src, CurrentTime);
    int rx, ry;
    XTranslateCoordinates(d, target, root, x, y, &rx, &ry, &child);
    XEvent e;
    send_msg(target, target, atom("XdndEnter"), (long)src, 5L << 24, (long)atom("text/uri-list"), 0, 0, NoEventMask);
    for (int i = 0; i < 2; i++) {
        send_msg(target, target, atom("XdndPosition"), (long)src, 0, ((long)(rx + 5 * i) << 16) | (ry + 5 * i), CurrentTime, (long)copy, NoEventMask);
        if (!wait_for(atom("XdndStatus"), &e)) { puts("no status"); return 1; }
        printf("status accept=%ld action=%s\n", e.xclient.data.l[1] & 1, e.xclient.data.l[4] ? XGetAtomName(d, e.xclient.data.l[4]) : "None");
    }
    if (!do_drop) {
        send_msg(target, target, atom("XdndLeave"), (long)src, 0, 0, 0, 0, NoEventMask);
        puts("left");
        return 0;
    }
    send_msg(target, target, atom("XdndDrop"), (long)src, 0, CurrentTime, 0, 0, NoEventMask);
    if (!wait_for(atom("XdndFinished"), &e)) { puts("no finished"); return 1; }
    printf("finished ok=%ld action=%s\n", e.xclient.data.l[1] & 1, e.xclient.data.l[2] ? XGetAtomName(d, e.xclient.data.l[2]) : "None");
    return 0;
}

static int target(const char *answer) {
    XSetWindowAttributes at = {.override_redirect = True, .event_mask = PropertyChangeMask};
    Window w = XCreateWindow(d, DefaultRootWindow(d), 600, 0, 200, 200, 0, CopyFromParent, InputOutput, CopyFromParent, CWOverrideRedirect | CWEventMask, &at);
    long version = 5;
    XChangeProperty(d, w, atom("XdndAware"), XA_ATOM, 32, PropModeReplace, (unsigned char *)&version, 1);
    XMapWindow(d, w);
    XFlush(d);
    puts("ready");
    fflush(stdout);
    Atom action = !strcmp(answer, "none") ? None : atom(!strcmp(answer, "move") ? "XdndActionMove" : "XdndActionCopy");
    Window src = 0;
    for (int spins = 0; spins < 1600; spins++) {
        while (XPending(d)) {
            XEvent e;
            XNextEvent(d, &e);
            if (e.type == SelectionNotify) {
                Atom type;
                int format;
                unsigned long n, after;
                unsigned char *data = NULL;
                XGetWindowProperty(d, w, atom("GOT"), 0, 4096, True, AnyPropertyType, &type, &format, &n, &after, &data);
                printf("data %s\n", data ? (char *)data : "(none)");
                send_msg(src, src, atom("XdndFinished"), (long)w, 1, (long)action, 0, 0, NoEventMask);
                return 0;
            }
            if (e.type != ClientMessage) continue;
            long *l = e.xclient.data.l;
            Atom t = e.xclient.message_type;
            if (t == atom("XdndEnter")) {
                src = (Window)l[0];
                printf("enter v%ld more=%ld first=%s\n", l[1] >> 24, l[1] & 1, XGetAtomName(d, (Atom)l[2]));
            } else if (t == atom("XdndPosition")) {
                printf("position %ld,%ld %s\n", l[2] >> 16, l[2] & 0xffff, XGetAtomName(d, (Atom)l[4]));
                send_msg(src, src, atom("XdndStatus"), (long)w, action != None, 0, 0, (long)action, NoEventMask);
            } else if (t == atom("XdndLeave")) {
                puts("leave");
                return 0;
            } else if (t == atom("XdndDrop")) {
                XConvertSelection(d, atom("XdndSelection"), atom("text/uri-list"), atom("GOT"), w, (Time)l[2]);
            }
            fflush(stdout);
        }
        struct timespec ts = {0, 5000000};
        nanosleep(&ts, NULL);
    }
    puts("timeout");
    return 1;
}

static void apply_state(Window w, long action, Atom a, Atom b) {
    Atom list[16], type;
    int n = 0, format;
    unsigned long count = 0, after;
    unsigned char *data = NULL;
    Atom prop = atom("_NET_WM_STATE");
    if (XGetWindowProperty(d, w, prop, 0, 16, False, XA_ATOM, &type, &format, &count, &after, &data) == Success && data) {
        for (unsigned long i = 0; i < count && n < 14; i++) list[n++] = ((long *)data)[i];
        XFree(data);
    }
    Atom change[2] = {a, b};
    for (int c = 0; c < 2; c++) {
        if (!change[c]) continue;
        int found = -1;
        for (int i = 0; i < n; i++) if (list[i] == change[c]) found = i;
        int on = action == 2 ? found < 0 : action == 1;
        if (on && found < 0) list[n++] = change[c];
        if (!on && found >= 0) list[found] = list[--n];
    }
    XChangeProperty(d, w, prop, XA_ATOM, 32, PropModeReplace, (unsigned char *)list, n);
    XFlush(d);
}

static int fake_wm(long ms) {
    Window root = DefaultRootWindow(d);
    Window check = XCreateSimpleWindow(d, root, 0, 0, 1, 1, 0, 0, 0);
    Atom wm_check = atom("_NET_SUPPORTING_WM_CHECK");
    XChangeProperty(d, check, wm_check, XA_WINDOW, 32, PropModeReplace, (unsigned char *)&check, 1);
    XChangeProperty(d, root, wm_check, XA_WINDOW, 32, PropModeReplace, (unsigned char *)&check, 1);
    XSelectInput(d, root, SubstructureNotifyMask);
    XFlush(d);
    puts("wm ready");
    fflush(stdout);
    for (long t = 0; t < ms; t += 5) {
        while (XPending(d)) {
            XEvent e;
            XNextEvent(d, &e);
            if (e.type != ClientMessage) continue;
            long *l = e.xclient.data.l;
            char *name = XGetAtomName(d, e.xclient.message_type);
            if (e.xclient.message_type == atom("_NET_WM_STATE")) {
                printf("%s %ld %s %s\n", name, l[0], l[1] ? XGetAtomName(d, l[1]) : "0", l[2] ? XGetAtomName(d, l[2]) : "0");
                apply_state(e.xclient.window, l[0], l[1], l[2]);
            } else {
                printf("%s %ld %ld %ld %ld %ld\n", name, l[0], l[1], l[2], l[3], l[4]);
            }
            fflush(stdout);
        }
        struct timespec ts = {0, 5000000};
        nanosleep(&ts, NULL);
    }
    XDeleteProperty(d, root, wm_check);
    XFlush(d);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3 || !(d = XOpenDisplay(NULL))) return 2;
    if (!strcmp(argv[1], "cursor")) {
        XFixesCursorImage *i = XFixesGetCursorImage(d);
        printf("cursor %dx%d hot %d,%d pixel %08lx\n", i->width, i->height, i->xhot, i->yhot, i->pixels[0] & 0xffffffff);
        return 0;
    }
    if (!strcmp(argv[1], "target")) return target(argv[2]);
    if (!strcmp(argv[1], "wm")) return fake_wm(atol(argv[2]));
    if (!strcmp(argv[1], "compositor")) {
        Window w = XCreateSimpleWindow(d, DefaultRootWindow(d), 0, 0, 1, 1, 0, 0, 0);
        Atom blur = atom("_KDE_NET_WM_BLUR_BEHIND_REGION");
        XChangeProperty(d, DefaultRootWindow(d), blur, blur, 8, PropModeReplace, (const unsigned char *)"", 0);
        XSetSelectionOwner(d, atom("_NET_WM_CM_S0"), w, CurrentTime);
        XSync(d, False);
        long ms = atol(argv[2]);
        struct timespec ts = {ms / 1000, ms % 1000 * 1000000};
        nanosleep(&ts, NULL);
        XDeleteProperty(d, DefaultRootWindow(d), blur);
        XCloseDisplay(d);
        return 0;
    }
    if (!strcmp(argv[1], "shape")) {
        int n = 0, order = 0;
        XRectangle *r = XShapeGetRectangles(d, strtoul(argv[2], NULL, 0), ShapeBounding, &n, &order);
        printf("rows %d first %d,%d %dx%d\n", n, r[0].x, r[0].y, r[0].width, r[0].height);
        return 0;
    }
    if (!strcmp(argv[1], "hog")) {
        Window w = XCreateSimpleWindow(d, DefaultRootWindow(d), 0, 0, 1, 1, 0, 0, 0);
        XSetSelectionOwner(d, atom("CLIPBOARD"), w, CurrentTime);
        XFlush(d);
        puts("hogging");
        fflush(stdout);
        struct timespec ts = {atol(argv[2]) / 1000, (atol(argv[2]) % 1000) * 1000000};
        nanosleep(&ts, NULL);
        return 0;
    }
    Window win = strtoul(argv[2], NULL, 0);
    if ((!strcmp(argv[1], "drop") || !strcmp(argv[1], "leave")) && argc >= 5)
        return drag(win, atoi(argv[3]), atoi(argv[4]), !strcmp(argv[1], "drop"));
    if (!strcmp(argv[1], "close")) {
        send_msg(win, win, atom("WM_PROTOCOLS"), (long)atom("WM_DELETE_WINDOW"), CurrentTime, 0, 0, 0, NoEventMask);
        puts("sent close");
        return 0;
    }
    if (!strcmp(argv[1], "ping")) {
        Window root = DefaultRootWindow(d);
        XSelectInput(d, root, SubstructureNotifyMask);
        send_msg(win, win, atom("WM_PROTOCOLS"), (long)atom("_NET_WM_PING"), 4242, (long)win, 0, 0, NoEventMask);
        XEvent e;
        if (!wait_for(atom("WM_PROTOCOLS"), &e)) { puts("no pong"); return 1; }
        printf("pong window=%s stamp=%ld\n", e.xclient.window == root ? "root" : "other", e.xclient.data.l[1]);
        return 0;
    }
    return 2;
}
