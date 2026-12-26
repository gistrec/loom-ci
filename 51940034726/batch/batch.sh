fixtures; pgrep Xvfb >/dev/null || display 1280x800
(apt-get install -y -qq gdb || (apt-get update -qq && apt-get install -y -qq gdb)) >/tmp/apt.log 2>&1; which gdb; nproc
for n in 1 2 3; do echo "ROUND $n"; stop; touch /tmp/app.log; date +%T.%N >> /tmp/app.log; (cd /tmp && exec setsid /app/Telegram/Telegram --root /tmp/roots/f$n --sample /tmp/fix --size 1100x740 >>/tmp/app.log 2>&1) &
for i in $(seq -w 1 30); do sleep 1; P=$(pgrep -x Telegram.bin | head -1); [ -n "$P" ] && echo "$n $i $(date +%T) cpu $(ps -o time=,pcpu= -p $P) wchan $(cat /proc/$P/task/$P/stat | cut -d' ' -f3,14,15)"; case $i in 04|08|12|16|22|30) shot r$n-$i;; esac; case $i in 06|10|14) gdb -p $P -batch -ex "bt 45" 2>/dev/null | grep '^#' | cut -c1-230 > $OUT/bt-$n-$i.txt; echo "-- main $i"; head -40 $OUT/bt-$n-$i.txt;; esac; done; done

auto
