#!/bin/bash
# usage: build.sh base|head   builds one side in ./source and puts the packed app and built.json into ./built/<side>
set -uo pipefail
side=$1; work=$PWD; out=$work/built/$side; mkdir -p "$out"
[ "$side" = base ] && commit=$BASE || commit=$HEAD
parts=(packages/Loom submodules/libprisma submodules/tlottie submodules/tinyasr submodules/nova submodules/tgcalls submodules/tg_owt third-party/twidget third-party/widget-sandbox tools/agent-harness)
engine=$work/source/packages/TelegramHost/.build/engine

place() (
  set -euxo pipefail
  if [ ! -d source ]; then
    git config --global --add safe.directory '*'
    git config --global url.https://github.com/.insteadOf git@github.com:
    git clone --quiet --filter=blob:none --no-checkout --single-branch --branch loom "https://github.com/$REPO.git" source
    git -C source remote add fork https://github.com/gistrec/telegram-macos.git
  fi
  cd source
  git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch --quiet --filter=blob:none origin "$commit" || git fetch --quiet --filter=blob:none fork "$commit"
  old=$(git rev-parse -q --verify HEAD || true); [ -d submodules/telegram-ios/.git ] || old=
  git checkout --quiet --detach "$commit"
  for part in "${parts[@]}"; do
    [ -n "$old" ] && [ "$(git rev-parse "$old:$part")" = "$(git rev-parse "$commit:$part")" ] && continue
    git submodule update --init --recursive --force --depth 1 -- "$part"
  done
  pin=$(git rev-parse "$commit:submodules/telegram-ios"); ios=submodules/telegram-ios
  if [ ! -d $ios/.git ]; then git clone --quiet --filter=blob:none --no-checkout --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git $ios; fi
  if [ "$(git -C $ios rev-parse HEAD)" != "$pin" ] || [ -z "$old" ]; then
    git -C $ios cat-file -e "$pin^{commit}" 2>/dev/null || git -C $ios fetch --quiet --filter=blob:none origin "$pin"
    git -C $ios checkout --quiet --detach "$pin"
    git -C $ios submodule update --init --depth 1 -- third-party/mtproto-engine third-party/td/td
  fi
  if [ -z "$old" ] || ! git diff --quiet "$old" "$commit" -- tools/engine submodules packages/Loom packages/PlatformServices packages/WalletEngine core-xprojects; then
    rm -rf "$engine"
    (cd packages/Loom/Devkit/gpui && rustup toolchain install)
    python3 -B tools/engine/stage.py "$engine"
    rm -rf "$engine"/cache/lean-*
  fi
  git status --short | head -20
)

make() (
  set -euxo pipefail
  cd source
  python3 -u -B packages/TelegramHost/build.py --engine "$engine"
  TELEGRAM_ENGINE=$engine python3 -u -B tools/package-app/package.py --configuration debug --tree packages/TelegramHost "$out/Telegram"
  rm -rf "$out/Telegram" "$out/Telegram-symbols"
)

# Not "place && make": bash ignores set -e inside a command that && follows.
{ place; code=$?; if [ $code = 0 ]; then make; code=$?; fi; exit $code; } 2>&1 | tee "$out/build.log"
code=${PIPESTATUS[0]}
df -h .
COMMIT=$(git -C source rev-parse HEAD) CODE=$code SIDE=$side python3 - "$out/built.json" <<'P'
import json, os, sys
e = os.environ
json.dump({"side": e["SIDE"], "repo": e["REPO"], "commit": e["COMMIT"], "build_exit": int(e["CODE"]), "run": int(e["GITHUB_RUN_ID"]), "ci_sha": e["CI_SHA"]}, open(sys.argv[1], "w"), indent=1)
P
[ "$code" = 0 ] || echo "::warning::the $side did not build"
exit 0
