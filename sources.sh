#!/bin/bash
# Checks out telegram-macos at $TG_SHA with the public submodules, in ./source.
set -euxo pipefail
git config --global --add safe.directory '*'
git config --global url.https://github.com/.insteadOf git@github.com:
git clone --quiet --filter=blob:none --no-checkout --single-branch --branch loom https://github.com/TelegramMessenger/telegram-macos.git source
cd source
git checkout --quiet --detach "$TG_SHA"
for path in "$@"; do
  git submodule update --init --recursive --force --depth 1 -- "$path" || echo "::warning::no $path"
done
git clone --quiet --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios rev-parse HEAD
git -C submodules/telegram-ios submodule update --init --depth 1 -- third-party/mtproto-engine third-party/td/td
