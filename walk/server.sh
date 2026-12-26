#!/bin/bash
# Runs batches of the branch app-walk-cmd inside a container without a network, and commits what they show to app-walk-out.
set -u
work=$PWD; mkdir -p "$work/walk-data/out"
docker build -q -t walk "$work/walk"
find app; tar -xzf "$(find app -name Telegram.tar.gz)" -C "$work/app" && find app -maxdepth 3 -name Telegram.tar.gz -delete
docker run -d --name walk --network none --shm-size 1g --cap-add SYS_PTRACE -v "$work/app:/app" -v "$work/walk-data:/walk" -v "$work/walk:/walk-lib:ro" walk sleep infinity
url="https://x-access-token:$TOKEN@github.com/$GITHUB_REPOSITORY.git"
git clone -q --single-branch --branch app-walk-cmd "$url" cmd || exit 1
if ! git clone -q --single-branch --branch app-walk-out "$url" out-repo; then
  git init -q -b app-walk-out out-repo; git -C out-repo remote add origin "$url"
fi
git -C out-repo config user.name app-walk; git -C out-repo config user.email app-walk@users.noreply.github.com
last=$(date +%s); finish=$(( last + ${MINUTES:-300} * 60 ))
mkdir -p out-repo/$GITHUB_RUN_ID; echo "ready $(date -u)" > out-repo/$GITHUB_RUN_ID/ready
save() { git -C out-repo add -A; git -C out-repo commit -qm "$1"; git -C out-repo push -q origin app-walk-out; }
save ready
while [ "$(date +%s)" -lt $finish ] && [ $(( $(date +%s) - last )) -lt $(( ${IDLE:-45} * 60 )) ]; do
  git -C cmd pull -q --ff-only 2>/dev/null
  for file in cmd/$GITHUB_RUN_ID/*.sh; do
    [ -f "$file" ] || continue
    name=$(basename "$file" .sh); out=$work/walk-data/out/$name
    [ -e "$out" ] && continue
    [ "$name" = stop ] && exit 0
    mkdir -p "$out"; cp "$file" "$out/batch.sh"; docker exec walk chmod -R a+rwX /walk
    before=$(docker exec walk sh -c 'wc -c < /tmp/app.log 2>/dev/null || echo 0')
    timeout 900 docker exec -e OUT=/walk/out/$name walk bash -c ". /walk-lib/lib.sh; . /walk/out/$name/batch.sh" > "$out/output.txt" 2>&1; echo "exit $?" >> "$out/output.txt"
    docker exec walk sh -c "tail -c +$((before + 1)) /tmp/app.log 2>/dev/null | cut -c1-600 | head -400" > "$out/app.log"
    sudo cp -r "$out" out-repo/$GITHUB_RUN_ID/; sudo chown -R "$(id -u)" out-repo
    save "$name"; last=$(date +%s)
  done
  sleep 3
done
