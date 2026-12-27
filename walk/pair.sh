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
count() { docker exec walk python3 /walk-lib/still.py count || echo '{"counted": {}, "unread": ["the count did not run"]}'; }
trace() { # trace SIDE ROUND STATE
  local pid before after total=0 runs=0 try file="$out/$1-$2-$3.blocks.txt"; pid=$(pgrep -x Telegram.bin | head -1)
  for try in 1 2 3 4; do
    before=$(count)
    sudo NAMES="$work/names-$1.txt" WORK="$WORK" python3 "$work/walk/blocks.py" "$pid" 30 > "$file" 2>&1
    after=$(count); read -r _ total runs < <(grep '^RESULT' "$file" || echo "RESULT 0 0")
    [ "$total" -gt 0 ] && break
  done
  BEFORE=$before AFTER=$after python3 - "$1" "$2" "$3" "$total" "$runs" "$try" >> "$out/traces.jsonl" <<'P'
import json, os, sys
side, number, state, events, runs, tries = sys.argv[1:]
before, after = json.loads(os.environ["BEFORE"]), json.loads(os.environ["AFTER"])
helpers = lambda one: sum(one["counted"].values()) - one["counted"].get("Telegram.bin", 0)
print(json.dumps({"side": side, "round": int(number), "state": state, "seconds": 30, "events": int(events), "runs": int(runs), "helpers_before": helpers(before), "helpers_after": helpers(after),
                  "counted": after["counted"], "unread": sorted({*before["unread"], *after["unread"]}), "tries": int(tries)}))
P
  tail -1 "$out/traces.jsonl"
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
wrong += [f"{where(row)}: Telegram.bin runs {row['counted'].get('Telegram.bin', 0)} times" for row in result["still"] + result["traces"] if row["counted"].get("Telegram.bin") != 1]
wrong += [f"{where(row)}: could not be read: {row['unread'][:3]}" for row in result["still"] + result["traces"] if row["unread"]]
wrong += [f"{where(s)}: the window is {'' if s['minimised'] else 'not '}minimised" for s in result["still"] if s["minimised"] != s["state"].startswith("minimised")]
wrong += [f"{len(result[name])} of 12 rows in {name}" for name in ("still", "traces") if len(result[name]) != 12]
wrong += [f"the {side} did not build" for side in built if built[side]["build_exit"]]
raise SystemExit("\n".join(wrong) or 0)
P
