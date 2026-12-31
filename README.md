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

- **telegram-ios:** upstream pins a commit that is not public. `native.py` tries it first and then takes the newest commit of the public branch `loom-macos-pin` that is not later than the base. `result.json` names the commit used in `telegram_ios`. A package that needs a newer TelegramCore API than that branch had on that day does not compile here. Then only a later base helps, once upstream has published its engine.
- **Libraries:** upstream's `scripts/configure_frameworks.sh` builds them, cut down to the level, from the base commit. They are cached by their inputs before any code of the tested commit runs. After an upstream change the latest older cache of the level is restored and upstream's own stamps rebuild what changed. A commit that changes the inputs is refused.
- **Xcode 27:** `scripts/xcode27.sh apply` runs after every checkout, as upstream documents. The build uses `--build-system native`, because the default one refuses packages that link Colors or BoundedMemory both directly and through SharedCore.

## The whole suite of a package on chosen commits

`check-suites.yml` lives on the branch `check-suites`. It stages the engine as `check-package.yml` does, runs every test of one package and only reports the outcomes. `check_package.py` is the shared code; its own workflow is on the branch `check-package`.

```sh
gh workflow run check-suites.yml -R gistrec/loom-ci --ref check-suites -f id=NAME -f base=SHA -f head=SHA -f package=ChatDrawnRows -f red=SHA -f mutant=SHA
gh workflow run check-suites.yml -R gistrec/loom-ci --ref check-suites -f id=NAME -f base=SHA -f head=SHA -f package=AssistantStudio -f mac=true
gh workflow run check-suites.yml -R gistrec/loom-ci --ref check-suites -f id=NAME -f base=SHA -f head=SHA -f package=PlatformMac -f mac=true -f linux=false
```

- With `red` or `mutant` the tests run on the head and on these commits, on Linux. Both must have the head as their only parent.
- Without them the tests run on the base and the head, on Linux and with `mac=true` on the Mac too.
- A test target that goes wrong runs twice. `failed` and `not_run` have what went wrong both times, `unsteady` the rest, which says nothing yet: `check-unsteady.yml` measures those. A target with `apart` failed in different tests both times, so its result counts only together with such a measurement. `failed_twice` has only the tests that both runs name as failed.
- Nothing here builds the call engine of `TelegramCallsCore`. A package that links it gets an empty `libcall_engine.so` in which every function returns zero of its type, or an empty text, the same one on all sides. `call_engine_stand_in` and `links_calls` say so. No call works in such a run, and `TelegramCallsCore` itself is refused.
- On the Mac Xcode may refuse to link a test bundle, because it holds a target that a dynamic library of the same package holds too. When this is its only complaint, the same on both sides, and the change edits nothing that decides what is built, SwiftPM runs the tests of both sides. `xcode_refused` has Xcode's words, `runner` is `swiftpm`, and Xcode's log is `*-xcode.log`. When SwiftPM stops only at an import that a manifest does not name, this module is built first and the build starts again; `went_on` names it. If Xcode refuses only the head, the job is red.
- A job is green when it knows the outcomes, also when tests fail or a file of the code does not compile. It is red when a submodule can't be fetched or a build fails without an error in the code, takes too long or meets a fault of the machine.

`part-linux` and `part-mac` have the result as `linux.json` and `mac.json`, with the logs.

`check-unsteady.yml` on the same branch measures how often tests fail that do so only now and then. It takes classes of XCTest in packages that SwiftPM tests.

```sh
gh workflow run check-unsteady.yml -R gistrec/loom-ci --ref check-suites -f id=NAME -f base=SHA -f head=SHA -f package=PlatformServices -f classes="PlatformServicesTests.PlatformTimerTests" -f system=mac
```

- Five jobs run 160 pairs of passes for every class. A pass is one process with one class. Both sides are built first, and then take turns, also in who starts.
- `part-mac-1` and the others have the outcome and the time of every test in every pass. Nothing is judged here.
- The number of passes is no input. The same commit as `base` and `head` is a control, which has to show no difference.

## A package that becomes complete on Linux

`check-package.yml` lives on the branch `check-package`. It checks one commit that ports a whole telegram-macos package.

```sh
gh workflow run check-package.yml -R gistrec/loom-ci --ref check-package -f id=NAME -f base=SHA -f head=SHA -f package=TelegramCallsCore
```

| Job | What must be true |
|---|---|
| `lint` | With the base's `tools/lint-linux`, on a Mac with Swift 6.2.3: the package is complete on the head, every recorded module still compiles, and the head's baseline is what `--update-baseline` writes |
| `linux` | With SwiftPM on both commits. On the head every module is a target on Linux, the package builds, a program with all its library modules links and runs, and its tests pass. On the base that must fail for a reason in the code |
| `mac` | The package's whole test suite runs on the base and the head. No test newly fails, is skipped, never finishes or disappears |

The artifact `result-check-package` holds `result.json`. Its `verdict` is `pass`, `fail` or `upstream`:

- `errors` are faults of the head or of the run itself, for example a job that stopped or left no result. One is enough for `fail`.
- `upstream` lists faults that the base already has, such as a wrong `total` in `tools/lint-linux.baseline.json`. Such a run is red too. The other lint checks then use a copy with the right number.
- `jobs.lint.unrecorded_on_base` lists modules and packages that compile and that neither commit has recorded. Upstream records them late, so they are only reported, unless they belong to the checked package.

`proof` says what the base lacked on Linux:

- `proven`: `reasons` names it, for example a module without a target, a compile error in the package or in a file the head changes, or a test that fails twice.
- `partial`: the base builds whole and the head runs more tests there. It counts only when the Mac ran some of these tests on the base already (`ported_tests`), else the verdict has `already_complete`.
- `whole`: nothing was left to port, `already_complete`.
- `unclear`: the base failed, but maybe because of the machine, the network or a timeout. That is the error `base_unclear`, never a proof. `first_errors` has the first messages.

With `-f system=windows` the package must already be whole for Linux on the base, in the `lint` and the `linux` job, else the error is `not_complete_yet`. Such a run shows that a port to Windows loses nothing on Linux and the Mac. It says nothing about Windows itself. A module that SwiftPM leaves out on Linux on both commits is only reported, as `missing_on_both`. When neither commit declares a test target on the Mac, the `mac` job only has to build both.

The `native` job builds every native library from the base, because `tools/lint-linux` skips modules whose headers are missing. It keeps them for 30 days as an artifact, and later runs with the same inputs take it from there. On Linux tgcalls isn't built, so a package that links it can't pass the `linux` job.

Every test target runs in its own process. `breakage` applies a patch from `breakages/` to the head to show that a fault is found; such a run never passes.
