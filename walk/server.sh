#!/bin/bash
# Runs the batches of walk/plan, or the one of a manual start, in a container without a network. Pictures and logs go to app-walk-out.
set -u
work=$PWD; mkdir -p "$work/walk-data/out" "$work/plan"
if [ -n "${BATCH:-}" ]; then printf '%s\n' "$BATCH" > plan/batch.sh; else cp walk/plan/*.sh plan/; fi
docker build -q -t walk "$work/walk"
package=$(find app -name Telegram.tar.gz); tar -xzf "$package" -C "$work/app"; rm "$package"
docker run -d --name walk --network none --shm-size 1g -v "$work/app:/app" -v "$work/walk-data:/walk" -v "$work/walk:/walk-lib:ro" walk sleep infinity
url="https://x-access-token:$TOKEN@github.com/$GITHUB_REPOSITORY.git"
git clone -q --depth 1 --single-branch --branch app-walk-out "$url" out-repo || exit 1
git -C out-repo config user.name app-walk; git -C out-repo config user.email app-walk@users.noreply.github.com
mkdir -p out-repo/$GITHUB_RUN_ID
for file in plan/*.sh; do
  name=$(basename "$file" .sh); out=$work/walk-data/out/$name; mkdir -p "$out"
  { echo "fixtures; pgrep Xvfb >/dev/null || display 1280x800"; cat "$file"; echo; echo auto; } > "$out/batch.sh"
  before=$(docker exec walk sh -c 'wc -c < /tmp/app.log 2>/dev/null || echo 0')
  timeout 900 docker exec -e OUT=/walk/out/$name walk bash -c ". /walk-lib/lib.sh; . /walk/out/$name/batch.sh" > "$out/output.txt" 2>&1; echo "exit $?" >> "$out/output.txt"
  docker exec walk sh -c "tail -c +$((before + 1)) /tmp/app.log 2>/dev/null | cut -c1-600 | head -400" > "$out/app.log"
  cp -r "$out" out-repo/$GITHUB_RUN_ID/
done
git -C out-repo add -A; git -C out-repo commit -qm "$GITHUB_RUN_ID"
for i in 1 2 3; do git -C out-repo push -q origin app-walk-out && break; git -C out-repo pull -q --rebase; done
