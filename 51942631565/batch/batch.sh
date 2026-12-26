fixtures; pgrep Xvfb >/dev/null || display 1280x800
file /app/Telegram/Telegram; head -c 400 /app/Telegram/Telegram | tr -cd '[:print:]\n' | head -20; ls -la /app/Telegram/Telegram*; id; grep -h . /proc/self/status | grep -i "cap\|seccomp"
cd /tmp; { echo "set pagination off"; echo "set confirm off"; echo "set disable-randomization off"; echo "run --root /tmp/roots/k1 --sample /tmp/fix --size 1100x740"; echo "info threads"; echo "bt 10"; } > /tmp/g.txt
timeout 100 gdb -batch -x /tmp/g.txt --args /app/Telegram/Telegram > /tmp/gdb.txt 2>&1 & sleep 95; shot x; tail -40 /tmp/gdb.txt | cut -c1-300

auto
