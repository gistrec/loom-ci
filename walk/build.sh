#!/bin/bash
# usage: build.sh base|head   builds one side in ./source and puts the packed app and built.json into ./built/<side>
set -uo pipefail
mapfile -t build_flags < <(python3 walk/store.py flags build.py)
mapfile -t package_flags < <(python3 walk/store.py flags package.py)
side=$1; work=$PWD; out=$work/built/$side; mkdir -p "$out"
[ "$side" = base ] && commit=$BASE || commit=$HEAD
parts=(packages/Loom submodules/libprisma submodules/tlottie submodules/tinyasr submodules/nova submodules/tgcalls submodules/tg_owt third-party/twidget third-party/widget-sandbox tools/agent-harness)
engine=$work/source/packages/TelegramHost/.build/engine

place() (
  set -euxo pipefail
  git config --global --add safe.directory '*'
  git config --global url.https://github.com/.insteadOf git@github.com:
  if [ ! -d source ]; then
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
  # The pin of telegram-ios is not public. Its public copy is the branch loom-macos-pin, one commit for both sides.
  # store.py names the commit, it depends on the base.
  ios=submodules/telegram-ios
  ios_commit=$(cd "$work" && python3 walk/store.py ios)
  if [ ! -d $ios/.git ]; then
    git clone --quiet --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git $ios
    git -C $ios checkout --quiet --detach "$ios_commit"
    git -C $ios submodule update --init --depth 1 -- third-party/mtproto-engine third-party/td/td
  fi
  # Also in an unpacked base the checkout has to be this commit.
  [ "$(git -C $ios rev-parse HEAD)" = "$ios_commit" ] || { echo "::error::telegram-ios is not at $ios_commit"; exit 1; }
  # A base whose tools/engine is newer than the next commit of telegram-ios may need that one.
  engine_time=$(git log -1 --format=%ct "$BASE" -- tools/engine $ios)
  next_time=$(git -C $ios log --format=%ct "$ios_commit..origin/loom-macos-pin" | tail -1)
  [ -z "$next_time" ] || [ "$engine_time" -lt "$next_time" ] || { echo "::error::tools/engine of the base is newer than the commit after telegram-ios $ios_commit: put a newer one into walk/store.py"; exit 1; }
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
  python3 -u -B packages/TelegramHost/build.py --engine "$engine" "${build_flags[@]}"
  # Without TELEGRAM_ENGINE: with it, packages/TelegramRust leaves out the library that a helper has to link. package.py finds the engine in the tree.
  python3 -u -B tools/package-app/package.py "${package_flags[@]}" "$out/Telegram"
  nm -n --defined-only packages/TelegramHost/.build/debug/Telegram | zstd -q -o "$out/names.zst"
  rm -rf "$out/Telegram" "$out/Telegram-symbols"
)

# Not "place && make": bash ignores set -e inside a command that && follows.
{ place; code=$?; if [ $code = 0 ]; then make; code=$?; fi; exit $code; } 2>&1 | tee "$out/build.log"
code=${PIPESTATUS[0]}
df -h .
IOS=$(git -C source/submodules/telegram-ios rev-parse HEAD) COMMIT=$(git -C source rev-parse HEAD) CODE=$code SIDE=$side python3 - "$out/built.json" <<'P'
import hashlib, json, os, sys
from pathlib import Path
e = os.environ
built = {"side": e["SIDE"], "repo": e["REPO"], "commit": e["COMMIT"], "telegram_ios": e["IOS"], "build_exit": int(e["CODE"]), "run": int(e["GITHUB_RUN_ID"]), "ci_sha": e["CI_SHA"]}
if e["SIDE"] == "head":
    # The manifest is that of the base in whose tree the head was built. A base that did not build has none.
    text = Path("store/manifest.json").read_bytes() if Path("store/manifest.json").is_file() else b""
    manifest = json.loads(text or b"{}")
    built |= {"base_run": manifest.get("run"), "base_artifact": manifest.get("artifact"), "base_manifest_sha256": hashlib.sha256(text).hexdigest() if text else None}
json.dump(built, open(sys.argv[1], "w"), indent=1)
P
[ "$code" = 0 ] || echo "::warning::the $side did not build"
exit 0
