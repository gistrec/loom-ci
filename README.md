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
