fixtures; pgrep Xvfb >/dev/null || display 1280x800
(apt-get install -y -qq gdb || (apt-get update -qq && apt-get install -y -qq gdb)) >/tmp/apt.log 2>&1
touch /tmp/app.log; for n in 1 2; do echo "ROUND $n"; stop; date +%T.%N >> /tmp/app.log; (cd /tmp && exec setsid /app/Telegram/Telegram --root /tmp/roots/g1 --sample /tmp/fix --size 1100x740 >>/tmp/app.log 2>&1) &
for i in $(seq -w 1 34); do sleep 1; P=$(pgrep -x Telegram.bin | head -1); echo "$n $i $(date +%T) cpu $(ps -o time= -p $P)"; case $i in 04|08|12|16|20|24|28|32) shot g$n-$i;; esac; done; done

auto
