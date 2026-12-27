#!/bin/bash
# Builds the full app of telegram-macos for Linux as its README says, in a clean tree. VARIANT says how the engine is named and whether build.py is edited.
set -uo pipefail
flags=(--engine "$PWD/engine"); word=
case $VARIANT in
  readme) ;;                                                          # packages/TelegramHost/README.md: --engine only
  exported) export TELEGRAM_ENGINE=$PWD/engine ;;                     # tools/engine/README.md: the variable is exported
  exported-calls) export TELEGRAM_ENGINE=$PWD/engine; word='"CallsMediaIsolation", ' ;;
  exported-all) export TELEGRAM_ENGINE=$PWD/engine; word=all ;;
esac
place() (
  set -euxo pipefail
  git config --global --add safe.directory '*'
  git config --global url.https://github.com/.insteadOf git@github.com:
  git clone --quiet --filter=blob:none --no-checkout --single-branch --branch loom https://github.com/TelegramMessenger/telegram-macos.git source
  cd source
  git checkout --quiet --detach "$COMMIT"
  for part in packages/Loom submodules/libprisma submodules/tlottie submodules/tinyasr submodules/nova submodules/tgcalls submodules/tg_owt third-party/twidget third-party/widget-sandbox tools/agent-harness; do
    git submodule update --init --recursive --force --depth 1 -- "$part"
  done
  git clone --quiet --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
  git -C submodules/telegram-ios submodule update --init --depth 1 -- third-party/mtproto-engine third-party/td/td
  (cd packages/Loom/Devkit/gpui && rustup toolchain install)
  env -u TELEGRAM_ENGINE python3 -B tools/engine/stage.py ../engine
  python3 - "$word" <<'P'
import sys
word, path = sys.argv[1], "packages/TelegramHost/build.py"
text, old = open(path).read(), 'if package in {"DocumentXPC", "TelegramXPC"} else {}'
assert text.count(old) == 1
if word: open(path, "w").write(text.replace(old, 'if True else {}' if word == "all" else old.replace("{", "{" + word, 1)))
P
  git diff
)
place || { echo "::error::$VARIANT: the tree could not be prepared"; exit 2; }
cd source
env | grep -c '^TELEGRAM_ENGINE=' || true
python3 -u -B packages/TelegramHost/build.py "${flags[@]}" --jobs "$(nproc)" 2>&1 | tee ../out/build.log
code=${PIPESTATUS[0]}; echo "$VARIANT: build.py ends with $code" | tee ../out/result.txt
if [ "$code" != 0 ]; then
  echo "::warning::$VARIANT: build.py ends with $code"
  # build.py stops at the first helper. This tries every one of them the same way.
  python3 -u -B - <<'P' 2>&1 | tee ../out/helpers.log
import importlib.util, os, subprocess, sys
sys.path.insert(0, "packages/TelegramHost")
spec = importlib.util.spec_from_file_location("build", "packages/TelegramHost/build.py"); b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
b.fingerprints()
told = []
for package, names in b.HELPERS.items():
    for name in names:
        try: b.build_helper(package, name, b.PACKAGE / ".build/helpers" / name, os.cpu_count()); told.append(f"{package} {name}: built")
        except (SystemExit, Exception) as reason: told.append(f"{package} {name}: FAILED {str(reason)[:120]}")
print("HELPERS", *told, sep="\n")
open("../out/result.txt", "a").write("\n".join(told) + "\n")
P
fi
cat ../out/result.txt
grep -hoE "undefined reference to '[^']*'|undefined symbol: [^ ]*" ../out/*.log | sort | uniq -c | sort -rn | head -60 | tee ../out/undefined.txt
exit "$code"
