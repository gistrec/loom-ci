#!/usr/bin/env python3
"""Asks GitHub which commit of telegram-ios belongs to bases that were built, and tries answers that must not be taken. Runs in walk-tests, with the network."""
import sys
import store

faults = []


def attempt(title, base, wanted):
    store.env["REPO"], store.env["BASE"] = "TelegramMessenger/telegram-macos", base
    try:
        found = store.ios()
    except LookupError as reason:
        found = f"refused: {reason}"
    good = found.startswith(wanted)
    print("ok    " if good else "WRONG ", title, found, flush=True)
    if not good:
        faults.append(title)


attempt("a base of 27 December, 16:51", "465bb5f515a8b144cbd55ff9d3eb3358adfa0cba", "d97259c9d03100d284a1a1fe1da3428795872cfc")
attempt("a base of 27 December, 21:21", "e4ba4aae2eac8154ce1e6e0a25204ac9e0eac58a", "c97d9c5c6f13121ee7a07d28bc79cea30e3a5c77")
attempt("a base of 28 December, 10:55", "817164588c1fe6c4076e5fe3000a9a15021c1016", "3c1574a8b61b3bdbf023c4633292e8b2f4daa09a")

one = lambda sha, date: {"sha": sha, "commit": {"committer": {"date": date}}}
for title, answer, wanted in (("exactly one", [one("a" * 40, "2026-12-28T10:00:00Z")], "a" * 40), ("none", [], "refused"), ("two", [one("a" * 40, "2026-12-28T10:00:00Z")] * 2, "refused"),
                              ("a short hash", [one("a" * 9, "2026-12-28T10:00:00Z")], "refused"), ("a later one", [one("a" * 40, "2026-12-28T12:00:01Z")], "refused")):
    asked = []
    store.api = lambda path: asked.append(path) or ({"merge_base_commit": one("b" * 40, "2026-12-28T12:00:00Z")} if "/compare/loom..." in path else answer)
    attempt(title, "c" * 40, wanted)
    if asked[-1] != "TelegramMessenger/Telegram-iOS/commits?sha=loom-macos-pin&until=2026-12-28T12:00:00Z&per_page=1":
        faults.append(f"asked {asked}")
print(*faults, sep="\n")
sys.exit(bool(faults))
