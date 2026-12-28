#!/usr/bin/env python3
"""Tries which commit of telegram-ios store.py chooses, with made-up answers of GitHub. Runs in walk-tests."""
import sys
import store

(new, repair), (old, _) = store.IOS
store.env = {"REPO": "a/b", "BASE": "c" * 40}
faults = 0
for status, wanted in (("ahead", new), ("identical", new), ("behind", old), ("diverged", old)):
    asked = []
    store.api = lambda path: asked.append(path) or {"status": status}
    found = store.ios()
    good = found == wanted and asked == [f"a/b/compare/{repair}...{'c' * 40}?per_page=1"]
    print("ok    " if good else "WRONG ", f"the base is {status}", found, asked)
    faults += not good


def refuse(path):
    raise OSError("GitHub does not answer")


store.api = refuse
try:
    print("WRONG  without an answer it chose", store.ios())
    faults += 1
except OSError:
    print("ok     without an answer it chooses nothing")
sys.exit(bool(faults))
