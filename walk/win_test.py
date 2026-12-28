#!/usr/bin/env python3
"""Tries win of lib.sh, what uses it, and the clicks by name, with made-up windows: xprop, xdotool, pgrep and names.py are faked. Runs before every walk."""
import os, shlex, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
faults = []


def window(pid=77, name='"Telegram"', wm_class='"telegram", "telegram"', owner=None, kind=None, state=""):
    line = lambda title, value, form: f"{title}{form}{value}" if value is not None else f"{title}:  not found."
    return {"about": "\n".join((line("_NET_WM_PID", pid, "(CARDINAL) = "), line("WM_CLASS", wm_class, "(STRING) = "), line("WM_TRANSIENT_FOR", owner, "(WINDOW): window id # "),
                                line("_NET_WM_WINDOW_TYPE", kind, "(ATOM) = "), line("WM_NAME", name, "(UTF8_STRING) = "))), "state": f"_NET_WM_STATE(ATOM) = {state}"}


def attempt(title, command, windows, code, out, says="", pids="77", active="", opened=""):
    ids = [f"0xa0000{number}" for number in range(1, len(windows) + 1)]
    cases = [f"'-root _NET_CLIENT_LIST') echo '_NET_CLIENT_LIST(WINDOW): window id # {', '.join(ids)}';;"]
    for one, about in zip(ids, windows):
        for name in (one, str(int(one, 16))):
            cases.append(f"'-id {name} _NET_WM_STATE') echo {shlex.quote(about['state'])};;")
            cases.append(f"'-id {name} '*) " + (f"echo {shlex.quote(about['about'])};;" if about["about"] else "return 1;;"))
    script = f"""set -u; SIDE=test; . "$HERE/lib.sh"; eval "$(grep -v '^fixtures; display' "$HERE/steps.sh")"
pgrep() {{ [ -n "{pids}" ] && [ "$*" = "-o -x Telegram.bin" ] && echo {pids}; }}
xprop() {{ case "$*" in {chr(10).join(cases)} *) echo "xprop $*" >&2; return 1;; esac; }}
xdotool() {{ if [ "$1" = getactivewindow ]; then echo {active}; else echo "xdotool $*"; fi; }}
sleep() {{ :; }}
python3() {{ shift; case "$*" in state) echo ${{STATE:-on}};; "el push button Lab Channel, *") echo 130 120 300 70;; "el push button Alice Cooper, *") echo 130 260 300 71;; el*) return 1;; *) echo "names $*";; esac; }}
OPENED="{opened}"
{command}"""
    with tempfile.TemporaryDirectory() as folder:
        done = subprocess.run(["bash", "-c", script], env={**os.environ, "OUT": folder, "HERE": str(HERE)}, capture_output=True, text=True)
        log = Path(folder, "walk.txt")
        told = log.read_text() if log.is_file() else ""
    # The reason stands in the log of the walk too, and never where a caller reads the id.
    good = (done.returncode, done.stdout.strip()) == (code, out) and (says in done.stdout + done.stderr and says in told if says else not done.stderr + told)
    print("ok    " if good else "WRONG ", title, done.returncode, repr(done.stdout), repr(done.stderr), flush=True)
    if not good:
        faults.append(title)


main, first, second = window(), str(0xa00001), str(0xa00002)
chat = window(name='"Message Lab"')
foreign = window(pid=5, name='"Telegram"', wm_class='"xmessage", "Xmessage"')
attempt("the old title", "win", [main], 0, first)
attempt("the title of a chat", "win", [chat], 0, first)
attempt("a title that looks like a property", "win", [window(name='"a\\nWM_TRANSIENT_FOR(WINDOW): _NET_WM_WINDOW_TYPE_DIALOG"')], 0, first)
attempt("another program is called Telegram", "win", [foreign, chat], 0, second)
attempt("another program has the class but its own process", "win", [window(pid=5), chat], 0, second)
attempt("a longer process id", "win", [window(pid=177), window(pid=770), chat], 0, str(0xa00003))
attempt("no process id, the class counts", "win", [window(pid=None, wm_class='"xmessage", "Xmessage"'), window(pid=None, name='"Message Lab"')], 0, second)
attempt("no process id, the class of a package", "win", [window(pid=None, wm_class='"org.telegram.desktop", "org.telegram.desktop"')], 0, first)
attempt("no process id, the earlier class", "win", [window(pid=None, wm_class='"org.telegram.loom.desktop", "org.telegram.loom.desktop"')], 0, first)
attempt("a dialog with an owner", "win", [chat, window(owner="0xa00001")], 0, first)
attempt("a dialog by its type", "win", [window(kind="_NET_WM_WINDOW_TYPE_DIALOG"), chat], 0, second)
attempt("a normal type is no dialog", "win", [window(kind="_NET_WM_WINDOW_TYPE_NORMAL")], 0, first)
attempt("a viewer without a name", "win", [chat, window(name=None)], 0, first)
attempt("a window that closes meanwhile", "win", [{"about": "", "state": ""}, chat], 0, second)
attempt("no window", "win", [], 1, "", "0 main windows")
attempt("only windows of others", "win", [foreign], 1, "", "0 main windows")
attempt("two main windows", "win", [main, chat], 1, "", f"2 main windows instead of one: {first} {second}")
attempt("the app is not running", "win", [chat], 1, "", "not running", pids="")
attempt("the window of the start", "win", [foreign, chat], 0, second, opened=f"77 {second}")
attempt("the main window is gone, a chat window is left", "win", [chat], 1, "", f"opened at its start, {second}, is gone: {first}", opened=f"77 {second}")
attempt("the media viewer is open", "win", [chat, window(name='"Media Viewer"')], 0, first, opened=f"77 {first}")
attempt("the media viewer is open and the main window is minimised", "hidden", [window(name='"Message Lab"', state="_NET_WM_STATE_HIDDEN"), window(name='"Media Viewer"')], 0, "", opened=f"77 {first}")
attempt("the media viewer has the focus", "unfocused", [chat, window(name='"Media Viewer"')], 0, "", active=second, opened=f"77 {first}")
attempt("an id that begins like the one of the start", "win", [chat], 1, "", "is gone", opened=f"77 {first[:-1]}")
attempt("the app was started again", "win", [chat], 0, first, opened=f"76 {second}")
attempt("nothing is said while the app starts", "WAITING=1 win", [], 1, "")
attempt("place takes that window", "place", [foreign, chat], 0, f"xdotool windowactivate --sync {second} windowmove {second} 40 30")
attempt("place without a window moves nothing", "place", [foreign], 0, "", "0 main windows")
attempt("minimised", "hidden", [foreign, window(name='"Message Lab"', state="_NET_WM_STATE_HIDDEN")], 0, "")
attempt("another window is minimised", "hidden", [window(pid=5, state="_NET_WM_STATE_HIDDEN"), chat], 1, "")
attempt("minimised without a window", "hidden", [], 1, "", "0 main windows")
attempt("it has the focus", "focused", [foreign, chat], 0, "", active=second)
attempt("another has the focus", "focused", [foreign, chat], 1, "", active=first)
attempt("another has the focus, asked the other way", "unfocused", [foreign, chat], 0, "", active=first)
attempt("without a window there is no answer about the focus", "unfocused", [foreign], 1, "", "0 main windows", active=first)
click = lambda place: f"xdotool mousemove {place}\nxdotool mousedown 1\nxdotool mouseup 1"
both = f"{click('280 155')}\n{click('280 295')}"
attempt("Alice's chat by its name", "alice", [chat], 0, both)
attempt("accessibility is on only meanwhile", "STATE=off; alice", [chat], 0, f"names on\n{both}\nnames off")
attempt("a chat that is not there", "STATE=off; grp", [chat], 1, "names on\n  there is the chat Lab Group: NO\nnames off", "there is the chat Lab Group: NO")
attempt("no chat without a window", "alice", [], 1, "chats can be opened: NO", "0 main windows")
attempt("a click by role and text", 'tap "push button" "Lab Channel, *"', [chat], 0, click("280 155"))
attempt("a role and text that is not there", 'tap "menu item" "New Story"', [chat], 1, 'there is menu item "New Story": NO', 'there is menu item "New Story": NO')
attempt("accessibility needs no window", "names off", [], 0, "names off")
attempt("a place kept in a variable called b", 'spot b "push button" "Lab Channel, *"; echo $b', [chat], 0, "280 155")
attempt("alice does not scroll", "alice 5", [chat], 1, "alice takes no number, it does not scroll: NO", "alice takes no number")
sys.exit(bool(faults))
