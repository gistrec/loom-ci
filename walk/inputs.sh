#!/bin/bash
# Refuses inputs that the rest does not expect.
set -eu
refuse() { echo "::error::$1"; exit 2; }
[ "$REPO" = TelegramMessenger/telegram-macos ] || refuse "repo has to be TelegramMessenger/telegram-macos"
[ "$SYSTEM" = linux ] || refuse "only linux works"
[[ $BASE =~ ^[0-9a-f]{40}$ && $HEAD =~ ^[0-9a-f]{40}$ ]] || refuse "base and head have to be full hashes"
[[ $STEPS =~ ^drivers/[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\.sh$ && -f $STEPS ]] || refuse "steps has to be an existing drivers/<name>/<file>.sh"
python3 walk/rounds.py "$STEPS" >/dev/null || refuse "the rounds of $STEPS can't be used, the reason is above"
[[ $BUILD_RUN =~ ^[0-9]+$ ]] || refuse "build has to be the id of a run"
