#!/bin/bash
# Walks both apps with the same step file, each in a fresh container without a network. The raw results lie in ./raw/<side>.
set -u
docker build -q -t walk walk || exit 1
for side in base head; do
  raw=$PWD/raw/$side; mkdir -p "$raw" "$PWD/app-$side"
  package=apps/app-$side/Telegram.tar.gz
  [ -f "$package" ] && tar -xzf "$package" -C "$PWD/app-$side"
  docker run -d --name "walk-$side" --network none --shm-size 1g -v "$PWD/app-$side:/app" -v "$raw:/out" -v "$PWD/walk:/walk-lib:ro" -v "$PWD/$STEPS:/walk-steps.sh:ro" walk sleep infinity
  timeout 2400 docker exec -e SIDE=$side -e OUT=/out "walk-$side" bash -c ". /walk-lib/lib.sh; . /walk-lib/steps.sh; . /walk-steps.sh; finish" > "$raw/output.txt" 2>&1
  echo $? > "$raw/exit"
  docker exec "walk-$side" sh -c 'cut -c1-600 /tmp/app.log 2>/dev/null | head -2000' > "$raw/app.log"
  docker rm -f "walk-$side" >/dev/null
done
sudo chown -R "$(id -u)" raw
exit 0
