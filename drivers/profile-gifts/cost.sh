# Processor time and memory of a profile with six gifts: with the gifts in sight, scrolled away, minimised, and the chat alone.
# rounds: 3
# The six files stand in the app itself, each has 180 pictures at 60 a second. The seed reads them as gift1.tgs to gift6.tgs.
n=0; for name in diamond ton_gift_blue ton_gift_green ton_gift_red premium_gift_3 premium_gift_12; do
  n=$((n + 1)); file=$(find /app/Telegram -name "$name.tgs" | head -1); [ -n "$file" ] && cp "$file" /tmp/fix/gift$n.tgs; done
export TG_OFFLINE_SEED_GIFTS=1
SIZE=1000x700
profile() { # opens the profile of Alice Cooper from the header of the chat, with accessibility on only meanwhile
  open_chats "Lab Channel" "Alice Cooper"; names on; sleep 1; tap "push button" "Alice Cooper, waiting*"; sleep 1; names off; sleep 3; }
SECS=30
step "Round $ROUND: start with six different gifts"
check "the six files are there" [ $n = 6 -a -s /tmp/fix/gift6.tgs ]
WARM=28 begin g$ROUND; open_chats "Lab Channel" "Alice Cooper"; pic $ROUND-0-chat; rest chat $ROUND
step "Round $ROUND: the profile, gifts in sight"
profile; pic $ROUND-1-profile; rest gifts $ROUND; pic $ROUND-2-after
step "Round $ROUND: scrolled until the photo is gone"
scroll ${AT_X:-540} ${AT_Y:-550} 30; sleep 3; pic $ROUND-3-scrolled; rest scrolled $ROUND
step "Round $ROUND: back at the top, then minimised"
scroll ${AT_X:-540} ${AT_Y:-550} -40; sleep 3; pic $ROUND-4-back
w=$(win) && xdotool windowminimize $w; rest minimised $ROUND
