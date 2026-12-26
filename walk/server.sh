#!/bin/bash
# Runs one batch in a container without a network. The host takes the profiles. Everything goes to the artifact.
set -u
work=$PWD; mkdir -p "$work/walk-data/out/batch"
sudo apt-get update -qq; sudo apt-get install -y -qq linux-tools-common "linux-tools-$(uname -r)" binutils >/dev/null; perf --version
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
docker build -q -t walk "$work/walk"
package=$(find app -name Telegram.tar.gz); tar -xzf "$package" -C "$work/app"; rm "$package"
find app -type f -size +5M | xargs ls -la; file app/Telegram/*.bin app/Telegram/bin/* 2>/dev/null | head
sudo ln -s "$work/app" /app
real=$(find app -name Telegram.bin -type f | head -1); full=$(find unpacked -type f -name 'Telegram' -size +50M 2>/dev/null | head -1)
if [ -n "$full" ]; then
  export SYMBOLS=$work/$full; id=$(readelf -n "$full" | awk '/Build ID/ {print $3}'); echo "ids $id $(readelf -n "$real" | awk '/Build ID/ {print $3}')"
  readelf -SW "$full" | grep -w '.text'; readelf -SW "$real" | grep -w '.text'
  [ -n "$id" ] && sudo mkdir -p "/usr/lib/debug/.build-id/${id:0:2}" && sudo cp "$full" "/usr/lib/debug/.build-id/${id:0:2}/${id:2}.debug"
fi
docker run -d --name walk --network none --shm-size 1g -v "$work/app:/app" -v "$work/walk-data:/walk" -v "$work/walk:/walk-lib:ro" walk sleep infinity
out=$work/walk-data/out/batch
{ echo "fixtures; pgrep Xvfb >/dev/null || display 1280x800"; printf '%s\n' "$BATCH"; echo; echo auto; } > "$out/batch.sh"
timeout 2400 docker exec -e OUT=/walk/out/batch walk bash -c ". /walk-lib/lib.sh; . /walk-lib/rest.sh; . /walk/out/batch/batch.sh" > "$out/output.txt" 2>&1 & pid=$!
while kill -0 $pid 2>/dev/null; do
  if [ -f walk-data/ask ]; then
    name=$(cat walk-data/ask); pids=$(pgrep -x Telegram.bin | paste -sd,)
    for try in 1 2 3 4; do
      sudo perf record -q -e cpu-clock -F 299 -g -p "$pids" -o /tmp/perf.data -- sleep 15 > /tmp/perf.log 2>&1
      [ "$(stat -c %s /tmp/perf.data 2>/dev/null || echo 0)" -gt 20000 ] && ! grep -qi 'no such process' /tmp/perf.log && break; tail -2 /tmp/perf.log
    done
    sudo perf report -i /tmp/perf.data --no-children -g none --sort comm,dso,symbol --stdio 2>/dev/null | grep -v '^#' | grep -v '^$' | head -70 > "$out/$name.flat.txt"
    sudo perf script -i /tmp/perf.data -F comm,tid,ip,sym 2>/dev/null | python3 "$work/walk/fold.py" > "$out/$name.stacks.txt"
    [ -f walk-data/trace ] && sudo SYMBOLS="${SYMBOLS:-}" python3 "$work/walk/blocks.py" "$pids" 10 > "$out/$name.blocks.txt" 2>&1
    sudo rm -f walk-data/ask walk-data/trace
  fi
  sleep 0.5
done
docker exec walk sh -c "cut -c1-600 /tmp/app.log | head -600" > "$out/app.log"
sudo chown -R "$(id -u)" walk-data; cat "$out/output.txt"
