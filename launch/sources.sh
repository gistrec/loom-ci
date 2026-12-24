set -euxo pipefail
git config --global --add safe.directory '*'
git config --global url."https://github.com/".insteadOf "git@github.com:"
mkdir -p out
git init -q tg
cd tg
git remote add origin "https://github.com/$SOURCE.git"
git fetch -q --depth 1 origin "$HEAD_SHA"
git checkout -q FETCH_HEAD
git submodule update --init --depth 1 -- packages/Loom
for name in submodules/libprisma submodules/tlottie submodules/tinyasr submodules/nova submodules/tgcalls third-party/twidget third-party/widget-sandbox; do
  git submodule update --init --depth 1 -- "$name" || echo "$name" >> ../out/absent.txt
done
git clone -q --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine
git -C submodules/telegram-ios rev-parse HEAD > ../out/telegram-ios.txt
mkdir -p "$GITHUB_WORKSPACE/engine"
python3 -B tools/portable-client/stage.py --engine "$GITHUB_WORKSPACE/engine" 2>&1 | tail -20
rm -rf "$GITHUB_WORKSPACE/engine/cache/lean-4.36.0"
df -h .
