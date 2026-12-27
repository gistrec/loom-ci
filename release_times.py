"""Measures on Windows how long the tests of PlatformIsolation wait until every handle of a helper is given back.
prepare FOLDER [who]   makes assertReleased print its waiting time; with "who" also every thread and the kinds of handles while it waits
run ROUNDS alone|suite|who   base and head take turns on this machine; writes out/<mode>.json and prints the distribution"""
import collections, json, os, pathlib, re, statistics, subprocess, sys, time

PACKAGE = "packages/PlatformIsolation"
SIDES = {"base": "D:/b", "head": "D:/h"}
ALONE = ["testAHelperSurvivesTheTicksOfLibdispatchAfterChannelsEnd", "testAStallAndACrashReleaseTheHelper", "testTheSharedChecksPassAndReleaseEveryHelper", "testAHelperWithoutIsolationOrThatCannotStartIsRefused"]
WHO = r'''
#ifdef _WIN32
#include <dbghelp.h>
#include <stdio.h>
#include <wchar.h>
#include <winternl.h>
#pragma comment(lib, "dbghelp.lib")
void isolated_probe_who(void) {
    static NTSTATUS(NTAPI *query)(HANDLE, int, PVOID, ULONG, PULONG);
    static struct { wchar_t name[64]; int count; } kinds[64];
    HANDLE process = GetCurrentProcess();
    if (!query) {
        query = (void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryObject");
        SymSetOptions(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS);
        SymInitialize(process, NULL, TRUE);
    }
    int found = 0;
    for (uintptr_t value = 4; value < 65536; value += 4) {
        BYTE bytes[2048];
        DWORD flags;
        if (!GetHandleInformation((HANDLE)value, &flags) || query((HANDLE)value, 2, bytes, sizeof(bytes), NULL) < 0) continue;
        UNICODE_STRING *name = (UNICODE_STRING *)bytes;
        int index = 0, length = name->Length / 2 < 63 ? name->Length / 2 : 63;
        while (index < found && (wcsncmp(kinds[index].name, name->Buffer, length) || kinds[index].name[length])) index++;
        if (index == 64) continue;
        if (index == found) { memset(&kinds[index], 0, sizeof(kinds[index])); memcpy(kinds[index].name, name->Buffer, length * 2); found++; }
        kinds[index].count++;
    }
    printf("WHO handles");
    for (int index = 0; index < found; index++) printf(" %ls=%d", kinds[index].name, kinds[index].count);
    printf("\n");
    HANDLE list = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    THREADENTRY32 entry = { sizeof(entry) };
    for (BOOL more = Thread32First(list, &entry); more; more = Thread32Next(list, &entry)) {
        if (entry.th32OwnerProcessID != GetCurrentProcessId() || entry.th32ThreadID == GetCurrentThreadId()) continue;
        HANDLE thread = OpenThread(THREAD_ALL_ACCESS, FALSE, entry.th32ThreadID);
        if (!thread) continue;
        FILETIME born, ended, kernel, user, now;
        GetThreadTimes(thread, &born, &ended, &kernel, &user);
        GetSystemTimeAsFileTime(&now);
        double age = (((uint64_t)now.dwHighDateTime << 32 | now.dwLowDateTime) - ((uint64_t)born.dwHighDateTime << 32 | born.dwLowDateTime)) / 1e7;
        DWORD64 places[24];
        int depth = 0;
        CONTEXT context = { .ContextFlags = CONTEXT_FULL };
        if (SuspendThread(thread) != (DWORD)-1) {
            if (GetThreadContext(thread, &context)) {
                STACKFRAME64 frame = { .AddrPC = { context.Rip, 0, AddrModeFlat }, .AddrFrame = { context.Rbp, 0, AddrModeFlat }, .AddrStack = { context.Rsp, 0, AddrModeFlat } };
                while (depth < 24 && StackWalk64(IMAGE_FILE_MACHINE_AMD64, process, thread, &frame, &context, NULL, SymFunctionTableAccess64, SymGetModuleBase64, NULL) && frame.AddrPC.Offset) places[depth++] = frame.AddrPC.Offset;
            }
            ResumeThread(thread);
        }
        printf("WHO thread %lu age %.1f", entry.th32ThreadID, age);
        for (int index = 0; index < depth; index++) {
            char room[sizeof(SYMBOL_INFO) + 256] = { 0 };
            SYMBOL_INFO *symbol = (SYMBOL_INFO *)room;
            symbol->SizeOfStruct = sizeof(SYMBOL_INFO);
            symbol->MaxNameLen = 255;
            IMAGEHLP_MODULE64 module = { sizeof(module) };
            DWORD64 offset = 0;
            BOOL hasModule = SymGetModuleInfo64(process, places[index], &module);
            printf(" | %s!%s", hasModule ? module.ModuleName : "?", SymFromAddr(process, places[index], &offset, symbol) ? symbol->Name : "?");
        }
        printf("\n");
        CloseHandle(thread);
    }
    CloseHandle(list);
    fflush(stdout);
}
#endif
'''


def prepare(folder, who):
    root = pathlib.Path(folder) / PACKAGE
    tests = root / "Tests/IsolatedProcessTests/IsolatedProcessTests.swift"
    text = tests.read_text(encoding="utf-8")
    start = "        let limit = Date(timeIntervalSinceNow: 15)\n"
    loop = "        while (isolated_probe_handles() > before.handles || Self.children().count > before.children), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }\n"
    if text.count(start + loop) != 1:
        sys.exit("assertReleased looks different")
    after = '        print("RELEASED \\(line) \\(15 - limit.timeIntervalSinceNow) \\(before.handles) \\(isolated_probe_handles())")\n'
    if who:
        loop = '''        var next = 0.5
        while (isolated_probe_handles() > before.handles || Self.children().count > before.children), Date() < limit {
            let waited = 15 - limit.timeIntervalSinceNow
            if waited >= next { print("WHO waited \\(waited) handles \\(isolated_probe_handles()) before \\(before.handles)"); isolated_probe_who(); next += 2 }
            Thread.sleep(forTimeInterval: 0.02)
        }
'''
        old = "        return (isolated_probe_handles(), Self.children().count)\n"
        if text.count(old) != 1:
            sys.exit("warmedUp looks different")
        text = text.replace(old, '        print("WHO before the test"); isolated_probe_who()\n' + old)
        probes = root / "Sources/IsolatedServiceProbes"
        with open(probes / "IsolatedServiceProbes.c", "a", encoding="utf-8", newline="") as file: file.write(WHO)
        with open(probes / "include/IsolatedServiceProbes.h", "a", encoding="utf-8", newline="") as file: file.write("#ifdef _WIN32\nvoid isolated_probe_who(void);\n#endif\n")
    tests.write_bytes(re.sub(re.escape(start) + ".*?\n(?=        XCTAssertLessThanOrEqual)", lambda _: start + loop + after, text, count=1, flags=re.S).encode("utf-8"))


def test(side, name):
    command = ["swift", "test", "--skip-build"] + (["--filter", f"IsolatedProcessTests/{name}$"] if name else [])
    began = time.time()
    done = subprocess.run(command, cwd=f"{SIDES[side]}/{PACKAGE}", capture_output=True, text=True, encoding="utf-8", errors="replace")
    rows, waits, current = [], [], None
    for line in (done.stdout + "\n" + done.stderr).splitlines():
        if m := re.search(r"Test Case '\S+\.(\w+)' started", line): current, waits = m[1], []
        elif m := re.search(r"RELEASED (\d+) ([\d.]+) (\d+) (\d+)", line): waits.append([int(m[1]), float(m[2]), int(m[3]), int(m[4])])
        elif m := re.search(r"Test Case '\S+\.(\w+)' (passed|failed) \(([\d.]+)", line): rows.append({"test": m[1], "result": m[2], "seconds": float(m[3]), "waits": waits})
        elif ": error: " in line: rows.append({"test": current, "error": line.split(": error: ", 1)[1][:300], "line": line.split(": error: ")[0][-6:]})
    return {"side": side, "alone": name, "exit": done.returncode, "wall": round(time.time() - began, 1), "rows": rows}, done.stdout + done.stderr


def run(rounds, mode):
    out = pathlib.Path("out"); out.mkdir(exist_ok=True)
    runs = []
    for number in range(1, rounds + 1):
        for side in ("base", "head") if number % 2 else ("head", "base"):
            for name in ALONE if mode == "alone" else [None]:
                result, log = test(side, name)
                runs.append(result | {"round": number})
                if mode == "who" or result["exit"]: (out / f"{mode}-{number}-{side}{'-' + name if name else ''}.log").write_text(log, encoding="utf-8")
        (out / f"{mode}.json").write_text(json.dumps(runs, indent=1))
        print(f"round {number} done", flush=True)
    waits, seconds, results, errors = (collections.defaultdict(lambda: {"base": [], "head": []}) for _ in range(4))
    for one in runs:
        for row in one["rows"]:
            if "error" in row: errors[f"{row['test']} line {row['line']}: {row['error'][:160]}"][one["side"]].append(one["round"]); continue
            seconds[row["test"]][one["side"]].append(row["seconds"]); results[row["test"]][one["side"]].append(row["result"])
            for index, (line, waited, before, after) in enumerate(row["waits"]): waits[f"{row['test']} line {line} wait {index + 1}"][one["side"]].append(waited)
    def show(title, table):
        print(f"\n{title}: least, quarter, middle, three quarters, most, how many above 1 s")
        for key, sides in sorted(table.items()):
            print(key)
            for side, values in sides.items():
                if len(values) > 1:
                    low, middle, high = statistics.quantiles(values, n=4)
                    print(f"   {side}: n {len(values)}  {min(values):.2f}  {low:.2f}  {middle:.2f}  {high:.2f}  {max(values):.2f}  above {sum(value > 1 for value in values)}")
    show("WAITED for the handles, seconds", waits)
    show("SECONDS of the whole test", {key: value for key, value in seconds.items() if key in ALONE or "Limited" in key})
    print("\nFAILURES")
    for key, sides in sorted(results.items()):
        failed = {side: values.count("failed") for side, values in sides.items()}
        if any(failed.values()): print(key, {side: f"{failed[side]} of {len(sides[side])}" for side in sides})
    for key, sides in sorted(errors.items()): print("  ", key, {side: len(values) for side, values in sides.items()})
    ends = {side: sum(1 for one in runs if one["side"] == side and not any("result" in row for row in one["rows"])) for side in SIDES}
    print("runs without any finished test:", ends)


if sys.argv[1] == "prepare": prepare(sys.argv[2], "who" in sys.argv[3:])
else: run(int(sys.argv[2]), sys.argv[3])
