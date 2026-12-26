fixtures; pgrep Xvfb >/dev/null || display 1280x800
(apt-get install -y -qq gdb || (apt-get update -qq && apt-get install -y -qq gdb)) >/tmp/apt.log 2>&1; cat /proc/sys/kernel/yama/ptrace_scope
touch /tmp/app.log; (cd /tmp && exec setsid /app/Telegram/Telegram --root /tmp/roots/h1 --sample /tmp/fix --size 1100x740 >>/tmp/app.log 2>&1) &
for i in $(seq 1 12); do sleep 1.5; P=$(pgrep -x Telegram.bin | head -1); gdb -p $P -batch -ex "bt 60" > /tmp/bt.txt 2>&1; echo "== $i $(date +%T)"; grep -E '^#' /tmp/bt.txt | cut -c1-260 | head -60; [ $i = 1 ] && tail -5 /tmp/bt.txt; done

auto
