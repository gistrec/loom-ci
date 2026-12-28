#!/usr/bin/env python3
"""Tries names.py with a made-up accessibility bus. Runs before every walk."""
import contextlib, io, os, runpy, subprocess, sys, types
from pathlib import Path
from unittest import mock

faults = []


class Node:
    def __init__(self, role, name, box, *children, pid=77):
        self.role, self.name, self.box, self.children, self.pid = role, name, box, children, pid

    def get_component_iface(self): return self
    def get_extents(self, _): return types.SimpleNamespace(**dict(zip(("x", "y", "width", "height"), self.box)))
    def get_child_count(self): return len(self.children)
    def get_child_at_index(self, index): return self.children[index]
    def get_role_name(self): return self.role
    def get_name(self): return self.name
    def get_process_id(self): return self.pid
    def clear_cache(self): pass


def app(*frames, pid=77): return Node("application", "Telegram", (0, 0, 0, 0), *frames, pid=pid)
def frame(name, *children): return Node("frame", name, (0, 0, 1100, 740), *children)


def attempt(title, arguments, apps, code, out):
    answers = {"xwininfo": "  Absolute upper-left X:  40\n  Absolute upper-left Y:  30\n  Width: 1100\n  Height: 740\n", "xprop": '_NET_WM_PID(CARDINAL) = 77\n_NET_WM_NAME(UTF8_STRING) = "Alice Cooper"\n'}
    repository = types.ModuleType("gi.repository")
    repository.Atspi = types.SimpleNamespace(get_desktop=lambda _: Node("desktop", "", (0, 0, 0, 0), *apps), CoordType=types.SimpleNamespace(WINDOW=1))
    repository.GLib, repository.Gio = types.SimpleNamespace(Error=type("Error", (Exception,), {})), None
    gi = types.ModuleType("gi")
    gi.require_version, gi.repository = lambda *_: None, repository
    printed, said, ended = io.StringIO(), io.StringIO(), 0
    with mock.patch.dict(sys.modules, {"gi": gi, "gi.repository": repository}), mock.patch.dict(os.environ, {"WINDOW": "1", "WAIT": "0.01"}), mock.patch.object(sys, "argv", ["names.py", *arguments]), \
            mock.patch.object(subprocess, "run", lambda command, **_: types.SimpleNamespace(stdout=answers[command[0]])), contextlib.redirect_stdout(printed), contextlib.redirect_stderr(said):
        try:
            runpy.run_path(str(Path(__file__).with_name("names.py")), run_name="__main__")
        except SystemExit as end:
            ended = end.code or 0
        except Exception as reason:
            ended = repr(reason)
    good = (ended, printed.getvalue().strip()) == (code, out)
    print("ok    " if good else "WRONG ", title, repr(ended), repr(printed.getvalue()), repr(said.getvalue()), flush=True)
    if not good:
        faults.append(title)


call, menu = Node("push button", "Call", (960, 12, 42, 40)), Node("menu item", "File", (429, 548, 135, 26))
outside = Node("push button", "Far", (1200, 12, 42, 40))
chat = frame("Alice Cooper", call, outside)
attempt("an element, at its place on the screen", ["el", "push button", "Call"], [app(chat)], 0, "1000 42 42 40")
attempt("one of two texts", ["el", "push button", "Video|Call"], [app(chat)], 0, "1000 42 42 40")
attempt("the beginning of a text", ["el", "push button", "Ca*"], [app(chat)], 0, "1000 42 42 40")
attempt("a part of a text is not enough", ["el", "push button", "Cal"], [app(chat)], 1, "")
attempt("another role", ["el", "menu item", "Call"], [app(chat)], 1, "")
attempt("a second one that is not there", ["el", "push button", "Call", "2"], [app(chat)], 1, "")
attempt("outside the window", ["el", "push button", "Far"], [app(chat)], 1, "")
attempt("only in another program", ["el", "push button", "Call"], [app(chat, pid=5)], 1, "")
attempt("the main window beside the viewer", ["el", "push button", "Call"], [app(frame("Media Viewer", menu), chat)], 0, "1000 42 42 40")
attempt("only in the viewer", ["el", "menu item", "File"], [app(frame("Media Viewer", menu), chat)], 1, "")
attempt("gone, and others are visible", ["gone", "menu item", "File"], [app(chat)], 0, "")
attempt("not gone", ["gone", "push button", "Call"], [app(chat)], 1, "")
attempt("gone, but no app is on the bus", ["gone", "menu item", "File"], [], 1, "")
attempt("gone, but only another program is on the bus", ["gone", "menu item", "File"], [app(chat, pid=5)], 1, "")
attempt("gone, but the app has no window", ["gone", "menu item", "File"], [app()], 1, "")
attempt("gone, but nothing has a text", ["gone", "menu item", "File"], [app(frame("", Node("panel", "", (0, 0, 9, 9))))], 1, "")
sys.exit(bool(faults))
