#!/bin/bash
# Measures both apps at rest on this one machine, in the order base, head, head, base. Everything goes to ./out; rest.json has the raw numbers.
set -u
work=$PWD; out=$work/out; mkdir -p "$out"
sudo apt-get update -qq; sudo apt-get install -y -qq linux-tools-common "linux-tools-$(uname -r)" binutils zstd >/dev/null; perf --version
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
docker build -q -t walk "$work/walk" || exit 1
for side in base head; do
  mkdir -p "app-$side"; tar -xzf "apps/app-$side/Telegram.tar.gz" -C "app-$side"; rm "apps/app-$side/Telegram.tar.gz"
  zstd -q -d "apps/app-$side/names.zst" -o "names-$side.txt"; wc -l "names-$side.txt"; cp "apps/app-$side/built.json" "$out/built-$side.json"
done
count() { docker exec walk sh -c "ls -l /proc/[0-9]*/exe 2>/dev/null | grep -c '/app/Telegram/[A-Za-z]*Service$'"; }
trace() { # trace SIDE ROUND STATE
  local pid before after total=0 runs=0 try file="$out/$1-$2-$3.blocks.txt"; pid=$(pgrep -x Telegram.bin | head -1)
  for try in 1 2 3; do
    before=$(count)
    sudo NAMES="$work/names-$1.txt" WORK="$WORK" python3 "$work/walk/blocks.py" "$pid" 30 > "$file" 2>&1
    after=$(count); read -r _ total runs < <(grep '^RESULT' "$file" || echo "RESULT 0 0")
    [ "$total" -gt 0 ] && break
  done
  echo "{\"side\": \"$1\", \"round\": $2, \"state\": \"$3\", \"seconds\": 30, \"events\": $total, \"runs\": $runs, \"helpers_before\": $before, \"helpers_after\": $after, \"tries\": $try}" >> "$out/traces.jsonl"
  echo "$1 $2 $3: $runs runs of the named work among $total blocks in 30 s, $before to $after helpers"
}
for turn in "base 1" "head 1" "head 2" "base 2"; do
  read -r side round <<< "$turn"; data=$work/data-$side-$round; mkdir -p "$data"
  sudo ln -sfn "$work/app-$side" /app
  docker rm -f walk >/dev/null 2>&1
  docker run -d --name walk --network none --shm-size 1g -v "$work/app-$side:/app" -v "$data:/walk" -v "$out:/out" -v "$work/walk:/walk-lib:ro" walk sleep infinity >/dev/null
  timeout 1500 docker exec -e SIDE="$side" -e ROUND="$round" -e OUT=/out walk bash -c ". /walk-lib/lib.sh; . /walk-lib/pair-steps.sh" 2>&1 & pid=$!
  while kill -0 $pid 2>/dev/null; do
    if [ -s "$data/ask" ]; then trace "$side" "$round" "$(cat "$data/ask")"; sudo rm -f "$data/ask"; fi
    sleep 0.5
  done
  docker exec walk sh -c "cut -c1-600 /tmp/app.log | head -400" > "$out/$side-$round-app.log"
done
sudo chown -R "$(id -u)" "$out"
MACHINE=$(lscpu | sed -n 's/^Model name: *//p') python3 - <<'P'
import json, os
lines = lambda name: [json.loads(line) for line in open(f"out/{name}")]
built = {side: json.load(open(f"out/built-{side}.json")) for side in ("base", "head")}
result = {"id": os.environ["ID"], "run": int(os.environ["GITHUB_RUN_ID"]), "ci_sha": os.environ["GITHUB_SHA"], "build_run": int(os.environ["BUILD"]), "machine": os.environ["MACHINE"], "threads": os.cpu_count(), "kernel": os.uname().release,
          "work": os.environ["WORK"], "order": ["base 1", "head 1", "head 2", "base 2"],
          "commits": {side: one["commit"] for side, one in built.items()}, "repo": {side: one["repo"] for side, one in built.items()}, "build_exit": {side: one["build_exit"] for side, one in built.items()}, "still": lines("still.jsonl"), "traces": lines("traces.jsonl")}
open("out/rest.json", "w").write(json.dumps(result, indent=1) + "\n")
print(json.dumps(result, indent=1))
where = lambda row: f"{row['side']} {row['round']} {row['state']}"
wrong = [f"{where(t)}: the trace recorded nothing" for t in result["traces"] if not t["events"]]
wrong += [f"{where(s)}: the app is not running" for s in result["still"] if not s["app_runs"]]
wrong += [f"{where(s)}: the window is {'' if s['minimised'] else 'not '}minimised" for s in result["still"] if s["minimised"] != s["state"].startswith("minimised")]
wrong += [f"{len(result[name])} of 12 rows in {name}" for name in ("still", "traces") if len(result[name]) != 12]
wrong += [f"the {side} did not build" for side in built if built[side]["build_exit"]]
raise SystemExit("\n".join(wrong) or 0)
P
