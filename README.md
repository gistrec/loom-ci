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

## Moving a module of telegram-macos to Rust

`rust-module.yml` measures a module in Swift, records its answers and holds a Rust crate against it. It is for [telegram-macos#4493](https://github.com/TelegramMessenger/telegram-macos/issues/4493) and needs neither the app nor its libraries.

```sh
gh workflow run rust-module.yml -R gistrec/loom-ci --ref rust-module -f id=NAME -f base=SHA -f module=clipboard-pictures -f crate=SHA
gh run download RUN -R gistrec/loom-ci -n rust-module-linux -D result
```

| Input | Meaning |
|---|---|
| `base` | Commit of telegram-macos with the Swift code, from upstream or my fork |
| `module` | Folder in `modules/` |
| `crate` | Commit with `rust/<crate>`. Empty: only Swift is measured and recorded, for the numbers that come before the port |
| `mutant` | One commit on top of `crate` that breaks `src` of a crate on purpose. The run is red if no test fails on it. Linux only |
| `reference` | `swift` by default. `crate` holds a faster version of a crate against the crate at `base`, see below |
| `mac` | Runs everything on a hosted Mac too and compares the answers of Swift on both systems |
| `random`, `seed` | How many more random and damaged inputs both versions get, and their seed |
| `pairs` | Pairs of new processes for each time |

The run is red when an answer differs, Rust panics or dies, a rule for the crate is broken, a test fails, or something was not measured. It is never red because of the speed: read the table.

### A module

`modules/<name>/` has:

- `module.json`: `crate` is the folder in `rust/`. `targets` are Swift modules, built in this order, each can import the ones before it. The last one is `Measure`, and the driver is compiled into it, so files listed there can stay `internal`. A file is a path (a folder takes every Swift file in it) or an object with `path`, `keep`, `before` and `after`. `keep` cuts lines out like `sed`: `["x"]` every line with `x`, `["x", "y"]` from the first `x` to the line before `y`, `["x", null]` to the end. `flags` go to the compiler. `also` lists more paths to fetch, for example the target of a link.
- `driver.swift`: `enum Driver: Module`, see `harness/Harness.swift`. `fixed` gives the ordinary, extreme and chosen damaged inputs, `random` one valid input, `large` the inputs that are measured. `run` is the only part that is timed. A stub for a type the module needs from the app goes here too.
- `driver.rs`: the same `prepare`, `run` and `digest` for the crate, see `harness/main.rs`. Needed with `crate` only.
- `recorder/`, optional: `run.sh` and its files. They are copied into the checkout of `crate` and run there. Put the program from the text of the request here, to see that it writes the recorded file again.

### What it does

- **Answers.** Swift writes the inputs, both programs read the same file. Every answer is a 64-bit digest of all its bytes, a refusal or the text of an error. The recorded set is `fixed` and 2,000 random inputs with seed 1, a third of them damaged. The random set comes on top. Rust runs twice, in Release and with overflow checks and debug assertions.
- **`answers.txt`** has up to 64 inputs in a line: name, place, outcome of each (`+` answer, `-` refusal, `!` error, `X` the process ended) and one digest. `inputs.bin` has the inputs, if they are under 20 MB. Inputs with other answers are in `different/`.
- **Times.** New processes in turns, Swift first and Rust first alternately, 5 samples each of at least 20 ms after a warm-up. On Linux once on one core, where the processor time is compared, and once on all cores from start to finish.
- **Memory.** The peak of a new process that has the input and makes one call. Linux counts from the moment the input is ready. The Mac counts the whole process, so a copy made in `prepare` is included there.
- **Rules.** `#![forbid(unsafe_code)]`, no `unsafe`, no comments, no outside packages, no build script or macro crate, `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` in Release and debug, all offline and with the lock file as it is. This is for the crate of the module, every other folder in `rust/` that differs between `base` and `crate`, and every crate that depends on one of them. Take the parent of `crate` as `base`, or the crates of others that landed in between are checked too. A crate that the commit doesn't change may fail a step in the same way as at the base: `fails_at_base` in `check.json`, and the run stays green. What such a crate already broke in the rules is in `problems_at_base`. The crate of the module has no such excuse.
- **Compiler.** The version in `rust/rust-toolchain.toml` of `crate`, for the checks and for the measured program. Without that file it is `RUST` in the workflow.
- **Files.** `inputs.json` has what ran, `check.json` the rules, steps and names of the tests for each crate, `tests.txt` the output of `cargo test --release`, `mutant.json` the tests on the mutant.

### A faster version of a crate that is there already

`-f reference=crate` builds the same `driver.rs` twice, around `rust/<crate>` at `base` and at `crate`, both with the compiler of `crate`. The old code gives the right answers and the times to beat. A program in Swift still writes the inputs, so `driver.swift` needs `enum Driver: Inputs` with `fixed`, `random` and `large` alone, and `module.json` needs `crate` alone.

- `compare.json` and `measure.json` have `old` where they have `swift` otherwise.
- Instead of the recorder, the `tests/` of the base replace those of the new code and have to pass. Tests inside `src/` can't be laid over: look at the diff there.
- The run is refused if `base` doesn't have the crate, or if nothing in its `src/` differs.

### What it does not do

- It does not build the app, and it does not run on Windows or Linux ARM.
- The machines are shared. Compare Swift and Rust of one run, not times of two runs.
- It does not check whether the inputs reach every branch of the module, and one mutant shows only that the tests see that one fault.
- It does not count the Swift lines of a request.
- Memory comes in pages of the whole process. For a module that needs only kilobytes, such as `qr-writer`, the column says nothing: count the heap apart.
- 64 bits of digest stand for the bytes. The bytes themselves are not kept.

### Trials

| Run | Module | Result |
|---|---|---|
| [52033668080](https://github.com/gistrec/loom-ci/actions/runs/52033668080) | `clipboard-pictures`, landed as telegram-macos#4654 | green on both systems, 205,721 inputs on each, no difference |
| [52034251229](https://github.com/gistrec/loom-ci/actions/runs/52034251229) | `qr-writer`, landed as telegram-macos#4642 | green on both systems, 104,248 inputs on each, no difference |
| [52033671913](https://github.com/gistrec/loom-ci/actions/runs/52033671913) | `clipboard-pictures` without a crate | green, Swift alone |
| [52033675855](https://github.com/gistrec/loom-ci/actions/runs/52033675855) | `clipboard-pictures`, a limit one too high on purpose | red, 10 of 5,721 and 83 of 20,000 answers differ |
