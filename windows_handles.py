"""Adds to the tests what tells why the handles come back late: the number of handles and threads every half second, and in the variant "timer" a libdispatch timer that runs before the first count."""
import sys
path, variant = "packages/PlatformIsolation/Tests/IsolatedProcessTests/IsolatedProcessTests.swift", sys.argv[1]
text = open(path, encoding="utf-8").read()
old = "        while (isolated_probe_handles() > before.handles || Self.children().count > before.children), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }\n"
assert text.count(old) == 1
text = text.replace(old, '''        print("HANDLES before \\(before.handles)")
        var next = Date()
        while (isolated_probe_handles() > before.handles || Self.children().count > before.children), Date() < limit {
            if Date() >= next { print("HANDLES \\(isolated_probe_handles()) left \\(Int(limit.timeIntervalSinceNow))"); next = Date(timeIntervalSinceNow: 1) }
            Thread.sleep(forTimeInterval: 0.02)
        }
        print("HANDLES at the end \\(isolated_probe_handles())")
''')
if variant == "timer":
    old = "    private func warmedUp() -> (handles: Int32, children: Int) {\n"
    assert text.count(old) == 1
    text = text.replace(old, old + '''        let clock = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "clock"))
        clock.setEventHandler {}
        clock.schedule(deadline: .now() + 1, repeating: 1)
        clock.resume()
        defer { clock.cancel() }
''')
open(path, "w", encoding="utf-8", newline="").write(text)
