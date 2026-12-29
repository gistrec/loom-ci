# What the recorder costs beside the real app, and whether the app shows fewer pictures because of it.
step "Start the app with the sample account"
begin film
alice; sleep 8
step "Record a playing video at both speeds, in turns"
TIMEFORMAT='%U %S %R'
for round in 1 2 3; do for rate in 10 30; do
  cost=$({ time ffmpeg -loglevel error -y -f x11grab -framerate $rate -video_size 1100x740 -i "$DISPLAY+40,30" -t 4 -c:v libx264 -qp 0 -preset ultrafast /tmp/cost.mkv </dev/null 2>/dev/null; } 2>&1)
  used=$(python3 /walk-lib/cpu.py 1 | python3 -c 'import json, sys; print(round(json.load(sys.stdin)["cpu"], 2))')
  note "round $round, $rate a second: recorder user, system, elapsed $cost; app alone for one second $used"
done; done
for round in 1 2 3; do for rate in none 10 30; do
  [ $rate = none ] || { ffmpeg -loglevel error -y -f x11grab -framerate $rate -video_size 1100x740 -i "$DISPLAY+40,30" -t 6 -c:v libx264 -qp 0 -preset ultrafast /tmp/cost.mkv </dev/null & pid=$!; sleep 0.5; }
  note "round $round, recorder $rate: the app used $(python3 /walk-lib/cpu.py 4 | python3 -c 'import json, sys; print(round(json.load(sys.stdin)["cpu"], 2))') s in 4 s"
  [ $rate = none ] || wait $pid
done; done
step "Film the playing video"
film video 40 30 1100 740 3 sleep 2
