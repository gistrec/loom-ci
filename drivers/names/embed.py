#!/usr/bin/env python3
"""embed.py FILE...   puts names.sh into step files, at their beginning or in place of an older copy. The walk mounts one file only, so each has its own copy.
embed.py --check FILE...   says whether the copies are the same as names.sh"""
import re, sys
from pathlib import Path

part = Path(__file__).with_name("names.sh").read_text()
check, files = sys.argv[1:2] == ["--check"], [Path(one) for one in sys.argv[1:] if one != "--check"]
old = re.compile(r"^# >>> names:.*?^# <<< names\n", re.S | re.M)
different = 0
for file in files:
    text = file.read_text()
    new = old.sub(lambda _: part, text, count=1) if old.search(text) else part + "\n" + text
    if check: different += new != text; print(file, "is up to date" if new == text else "HAS ANOTHER COPY")
    elif new != text: file.write_text(new)
sys.exit(bool(different))
