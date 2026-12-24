set -uxo pipefail
ROOT=$PWD
cd tg
git rev-parse HEAD > "$ROOT/out/head.txt"
git -C packages/Loom rev-parse HEAD >> "$ROOT/out/head.txt"
python3 -B "$ROOT/launch/probe.py" "$PWD" "$ROOT/engine" "$ROOT/out/probe.json" 2>&1 | tee "$ROOT/out/probe.log" | tail -80
