set -uxo pipefail
ROOT=$PWD
cd tg
python3 -B tools/lint-linux --all --errors 0 --jobs 4 --engine "$ROOT/engine" --json > "$ROOT/out/lint.json" 2> "$ROOT/out/lint.err"
echo "lint exit $?" | tee "$ROOT/out/lint.exit"
tail -40 "$ROOT/out/lint.err"
head -c 600 "$ROOT/out/lint.json"
python3 -B "$ROOT/launch/probe.py" "$PWD" "$ROOT/engine" "$ROOT/out/probe.json" 2>&1 | tee "$ROOT/out/probe.log" | tail -80
