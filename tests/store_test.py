#!/usr/bin/env python3
"""Asks GitHub which commit of telegram-ios belongs to bases of ours that were built. Runs in walk-tests, with the network."""
import sys
import store

faults = 0
for base, date, wanted in (("465bb5f5", "2026-12-27T16:51:45Z", "d97259c9d03100d284a1a1fe1da3428795872cfc"), ("e4ba4aae", "2026-12-27T21:21:40Z", "c97d9c5c6f13121ee7a07d28bc79cea30e3a5c77"),
                           ("81716458", "2026-12-28T10:55:30Z", "3c1574a8b61b3bdbf023c4633292e8b2f4daa09a")):
    found = store.ios(date)
    print("ok    " if found == wanted else "WRONG ", base, date, found)
    faults += found != wanted
sys.exit(bool(faults))
