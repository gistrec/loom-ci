fixtures; pgrep Xvfb >/dev/null || display 1280x800
touch /tmp/app.log; cd /tmp
{ echo "set pagination off"; echo "set confirm off"; echo "set disable-randomization off"; echo "set breakpoint pending on"; echo "handle SIGUSR2 stop print nopass"; echo "handle SIGUSR1 SIGPIPE SIGALRM SIGPROF SIGCHLD nostop noprint pass"; echo "run --root /tmp/roots/k1 --sample /tmp/fix --size 1100x740"; for i in $(seq 16); do echo "echo \\n=====STOP $i\\n"; echo "thread 1"; echo "bt 70"; echo "continue"; done; } > /tmp/g.txt
B=/app/Telegram/Telegram.bin
(setsid gdb -batch -x /tmp/g.txt --args $B > /tmp/gdb.txt 2>&1) &
for i in $(seq 200); do sleep 1; pgrep -x Telegram.bin >/dev/null && win >/dev/null && break; done; echo "window after $i"; sleep 3; shot a0
for i in $(seq 14); do P=$(pgrep -x Telegram.bin | tail -1); kill -USR2 $P; sleep 5; shot s$i; done
sed -E 's/0x[0-9a-f]+ in //; s/ \(.*\) (at|from) / \1 /' /tmp/gdb.txt | grep -E '^#|STOP|rror|signal' | cut -c1-230 | head -700

auto
