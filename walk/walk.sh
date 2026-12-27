#!/bin/bash
# Walks both apps with the same step file, each in a fresh container without a network. The raw results lie in ./raw/<side>.
set -u
docker build -q -t walk walk || exit 1
# The app gets a cgroup of its own, so that its processor time is not mixed with that of the display and of the steps.
# Only the runner can make one. With --cgroupns host the container may move its processes there.
group() { sudo mkdir -p "/sys/fs/cgroup/walk-$1" && echo "--cgroupns host -v /sys/fs/cgroup/walk-$1:/app-cgroup"; }
docker run --rm --network none $(group test) -v "$PWD/walk:/walk-lib:ro" walk python3 /walk-lib/cpu_test.py || { echo "::error::cpu.py measures wrongly here"; exit 1; }
for side in base head; do
  raw=$PWD/raw/$side; mkdir -p "$raw" "$PWD/app-$side"
  package=apps/app-$side/Telegram.tar.gz
  [ -f "$package" ] && tar -xzf "$package" -C "$PWD/app-$side"
  docker run -d --name "walk-$side" $(group "$side") --network none --shm-size 1g -v "$PWD/app-$side:/app" -v "$raw:/out" -v "$PWD/walk:/walk-lib:ro" -v "$PWD/$STEPS:/walk-steps.sh:ro" walk sleep infinity
  timeout 2400 docker exec -e SIDE=$side -e OUT=/out "walk-$side" bash -c ". /walk-lib/lib.sh; . /walk-lib/steps.sh; . /walk-steps.sh; finish" > "$raw/output.txt" 2>&1
  echo $? > "$raw/exit"
  docker exec "walk-$side" sh -c 'cut -c1-600 /tmp/app.log 2>/dev/null | head -2000' > "$raw/app.log"
  docker rm -f "walk-$side" >/dev/null
done
sudo chown -R "$(id -u)" raw
exit 0
