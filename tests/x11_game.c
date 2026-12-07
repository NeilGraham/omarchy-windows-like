// An X11 window for the nested tests that behaves as a fullscreen game under
// Wine does: when it loses the keyboard, it asks for it back.
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <unistd.h>

int main(void) {
  Display *d = XOpenDisplay(NULL);
  if (!d)
    return 1;
  Window root = DefaultRootWindow(d);
  Window w = XCreateSimpleWindow(d, root, 0, 0, 1280, 800, 0, 0, 0x203060);
  XClassHint class = {"steam_app_1", "steam_app_1"};
  XSetClassHint(d, w, &class);
  XStoreName(d, w, "game");
  XSelectInput(d, w, FocusChangeMask);
  XMapWindow(d, w);
  for (;;) {
    XEvent e;
    XNextEvent(d, &e);
    if (e.type != FocusOut)
      continue;
    usleep(15000);
    XEvent ask = {.xclient = {.type = ClientMessage, .window = w, .message_type = XInternAtom(d, "_NET_ACTIVE_WINDOW", False), .format = 32}};
    ask.xclient.data.l[0] = 1;
    XSendEvent(d, root, False, SubstructureRedirectMask | SubstructureNotifyMask, &ask);
    XFlush(d);
  }
}
