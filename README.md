# loom-ci

Runs the tests of one commit from my forks of [Loom](https://github.com/TelegramMessenger/Loom) and [telegram-macos](https://github.com/TelegramMessenger/telegram-macos) before I open a pull request.

`check.py` runs the chosen tests on the commit, then again with everything outside `Tests/` put back to the base. A useful regression test passes in the first run and fails in the second. When a commit only changes tests, the second run is the base itself. It also runs Loom's own `scripts/unsafe-diff.sh` on the diff.

The result is `result.json` in the `result-mac` and `result-linux` artifacts.

```sh
gh workflow run check.yml -R gistrec/loom-ci -f id=NAME -f repo=gistrec/Loom -f head=SHA \
  -f upstream=TelegramMessenger/Loom -f base=SHA -f filter=IntegerOrderingTests -f linux=true
python3 -m unittest discover -s tests
```

## telegram-macos packages that depend on SharedCore

These packages need the `telegram-ios` submodule, generated sources and native libraries. The `native` input picks how much of that to prepare. It is `none` by default.

| `native` | Libraries | Packages, for example |
|---|---|---|
| `base` | OpenSSL, mozjpeg, libwebp | TelegramContext, TelegramTheme, TelegramUtils, LockdownMode, InputDataUI, InputView |
| `media` | `base`, opus, vpx, dav1d, ffmpeg, the speech libraries | WebAppUI, GalleryUI, AuthUI, TelegramMedia, StarsUI, StatisticsUI |
| `widgets` | `media`, tlottie, the litehtml parser, Nova | SettingsUI, InstantPageUI, HTMLBubbles |
| `calls` | `media`, OpenH264, WebRTC, tde2e | CallsUI, TelegramCallsCore, PrivateCallScreen, NewsUI |
| `chat` | everything above, the wallet engine | ChatUI, PeerInfoUI, StoriesUI, ChatListUI |

```sh
gh workflow run check.yml -R gistrec/loom-ci -f id=NAME -f repo=gistrec/telegram-macos -f head=SHA \
  -f upstream=TelegramMessenger/telegram-macos -f base=SHA -f filter=WebAppUITests -f package=WebAppUI -f native=media
```

- **telegram-ios:** upstream pins a commit that is not public. `native.py` tries it first and then uses the public branch `loom-macos-pin`. `result.json` names the commit used in `telegram_ios`. A package that needs a newer TelegramCore API than that branch has does not compile here.
- **Libraries:** upstream's `scripts/configure_frameworks.sh` builds them, cut down to the level, from the base commit. They are cached by their inputs before any code of the tested commit runs. After an upstream change the latest older cache of the level is restored and upstream's own stamps rebuild what changed. A commit that changes the inputs is refused.
- **Xcode 27:** `scripts/xcode27.sh apply` runs after every checkout, as upstream documents. The build uses `--build-system native`, because the default one refuses packages that link Colors or BoundedMemory both directly and through SharedCore.

## Counting instructions

`driver` counts the instructions of a small program on two Loom commits instead of running tests. `count.py` builds the driver in release mode against both, runs each workload under Callgrind and compares the output.

```sh
gh workflow run check.yml -R gistrec/loom-ci --ref count -f id=NAME -f repo=gistrec/Loom -f upstream=TelegramMessenger/Loom \
  -f base=SHA -f head=SHA -f filter=. -f driver=json
gh run download RUN -R gistrec/loom-ci -n result-count -D result
```

`filter` is a regular expression over workload names. The result is `report.md` and `result.json`; the run fails when an output differs.

A driver is a folder in `drivers/` with one Swift file. It may import any target that Loom builds on Linux.

```swift
import LoomCore

try count([
    Workload("name", iterations: 5) {
        let input = makeInput()
        return { index in work(input) }
    } digest: { output, digest in digest.add(output) }
])
```

Only the inner closure is counted: the cost of one operation is N + 1 runs minus one run, divided by N. `digest` sees each output in a separate run.

Swift 6.4 misreads the UTF-16 length of long non-ASCII strings when the heap lies below 2 GB, as it does under Valgrind by default. `count.py` starts the heap at 8 GB, and `Harness.swift` checks such a string before and after each run. A driver needs nothing for this.

Optional files beside the driver:

- `files.txt`: one `owner/repo/SHA/path` per line. The file or folder lands in the working folder of the driver under its last name.
- `watch.txt`: one regular expression per line over function names. The report gives the cost of each group.

## Counting whole LoomDesktop frames

`count-desktop.yml` packages LoomDesktop from two Loom commits with upstream's `package.sh`, plays scenes of LoomLayoutBench in Xvfb under Callgrind and compares the instructions of one frame. The commits may be in upstream or in my fork.

```sh
gh workflow run count-desktop.yml -R gistrec/loom-ci --ref count-desktop -f id=NAME -f base=SHA -f head=SHA \
  -f scenes=chat-rich-text,emoji-search-morph
gh run download RUN -R gistrec/loom-ci -n result-count-desktop -D result
```

- The artifact also has the Callgrind profile of the main thread for the first run of each scene and side, for questions the tables leave open, such as who calls `swift_beginAccess`.
- `desktop_frames.c` starts the count before frame 0 and stops it after the last one, so the start, the 30 warm-up frames and the end of the bench are left out. It also gives Rust's hash maps a fixed seed.
- `report.md` has the main thread, the whole process and the top functions of the main thread. The whole process includes Mesa's software renderer.
- Each side of a scene is played twice. The run fails when the main thread differs by more than 1 % between two runs of one build.
- Packages and the Rust dependencies are cached. Runs go in parallel. When two of them build the same commit, the first one to finish saves its package and the other keeps its own.
