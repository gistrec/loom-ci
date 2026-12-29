#!/bin/bash
# Walks both apps with the same step file, each in a fresh container without a network. The raw results lie in ./raw/<side>.
set -u
plan=$(python3 walk/rounds.py "$STEPS") || { echo "::error::nothing is walked: the rounds of $STEPS can't be used"; exit 1; }
read -r rounds seconds <<< "$plan"
# A base that doesn't compile is walked all the same, without an app: a change may repair just that. Anything else that is missing stops here.
missing() { echo "::error::nothing is walked: $1"; exit 1; }
for side in base head; do
  code=$(python3 -c 'import json, sys; print(int(json.load(open(sys.argv[1]))["build_exit"]))' "apps/app-$side/built.json") || missing "the $side has no built.json that can be read"
  if [ "$code" = 0 ]; then [ -f "apps/app-$side/Telegram.tar.gz" ] || missing "the $side was built, but its app is not there"
  elif [ $side = head ]; then missing "the head was not built, see its build.log"
  else echo "::warning::the base was not built, see its build.log: its steps run without an app"; fi
done
docker build -q -t walk walk || exit 1
# The app gets a cgroup of its own, so that its processor time is not mixed with that of the display and of the steps.
# Only the runner can make one. With --cgroupns host the container may move its processes there.
group() { sudo mkdir -p "/sys/fs/cgroup/walk-$1" && echo "--cgroupns host -v /sys/fs/cgroup/walk-$1:/app-cgroup"; }
docker run --rm --network none $(group test) -v "$PWD/walk:/walk-lib:ro" walk python3 /walk-lib/cpu_test.py || { echo "::error::cpu.py measures wrongly here"; exit 1; }
docker run --rm --network none $(group test) -v "$PWD/walk:/walk-lib:ro" walk python3 /walk-lib/memory_test.py || { echo "::error::memory.py measures wrongly here"; exit 1; }
docker run --rm --network none -v "$PWD/walk:/walk-lib:ro" walk python3 /walk-lib/win_test.py || { echo "::error::lib.sh finds the wrong window or clicks a wrong place"; exit 1; }
docker run --rm --network none -v "$PWD/walk:/walk-lib:ro" walk python3 /walk-lib/names_test.py || { echo "::error::names.py finds the wrong element"; exit 1; }
# Both containers stay, and the sides take turns: base head, head base, base head. Only one app runs at a time.
for side in base head; do
  raw=$PWD/raw/$side; mkdir -p "$raw" "$PWD/app-$side"
  package=apps/app-$side/Telegram.tar.gz
  [ ! -f "$package" ] || tar -xzf "$package" -C "$PWD/app-$side" || missing "the app of the $side can't be unpacked"
  docker run -d --name "walk-$side" $(group "$side") --network none --shm-size 1g -v "$PWD/app-$side:/app" -v "$raw:/out" -v "$PWD/walk:/walk-lib:ro" -v "$PWD/$STEPS:/walk-steps.sh:ro" walk sleep infinity
done
for round in $(seq "$rounds"); do
  [ $((round % 2)) = 1 ] && order="base head" || order="head base"
  for side in $order; do
    timeout "$seconds" docker exec -e SIDE=$side -e ROUND=$round -e OUT=/out "walk-$side" bash -c ". /walk-lib/lib.sh; . /walk-lib/steps.sh; . /walk-steps.sh; finish" >> "raw/$side/output.txt" 2>&1
    echo $? >> "raw/$side/exit"
    # Every round has to reach its end, not only one of them.
    sudo mv "raw/$side/done" "raw/$side/done-$round" 2>/dev/null || touch "raw/$side/broken"
  done
done
for side in base head; do
  docker exec "walk-$side" sh -c 'cut -c1-600 /tmp/app.log 2>/dev/null | head -2000' > "raw/$side/app.log"
  docker rm -f "walk-$side" >/dev/null
done
sudo chown -R "$(id -u)" raw
for side in base head; do [ -e "raw/$side/broken" ] || touch "raw/$side/done"; done
exit 0
