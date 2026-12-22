# loom-ci

Runs the tests of one commit from my forks of [Loom](https://github.com/TelegramMessenger/Loom) and [telegram-macos](https://github.com/TelegramMessenger/telegram-macos) before I open a pull request.

`check.py` runs the chosen tests on the commit, then again with everything outside `Tests/` put back to the base. A useful regression test passes in the first run and fails in the second. When a commit only changes tests, the second run is the base itself. It also runs Loom's own `scripts/unsafe-diff.sh` on the diff.

The result is `result.json` in the `result-mac` and `result-linux` artifacts.

```sh
gh workflow run check.yml -R gistrec/loom-ci -f id=NAME -f repo=gistrec/Loom -f head=SHA \
  -f upstream=TelegramMessenger/Loom -f base=SHA -f filter=IntegerOrderingTests -f linux=true
python3 -m unittest discover -s tests
```
