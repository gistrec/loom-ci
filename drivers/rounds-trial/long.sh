# Processor time and memory of a profile with six gifts: playing, still (motion reduced in the settings of the desktop), offscreen (scrolled until the photo is gone), minimised, and the chat alone.
# rounds: 12
# minutes: 6
# The six files stand in the app itself, each has 180 pictures at 60 a second. The seed reads them as gift1.tgs to gift6.tgs.
n=0; for name in diamond ton_gift_blue ton_gift_green ton_gift_red premium_gift_3 premium_gift_12; do
  n=$((n + 1)); rm -f /tmp/fix/gift$n.tgs; file=$(find /app/Telegram -name "$name.tgs" -size +0 | head -1); [ -z "$file" ] || cp "$file" /tmp/fix/gift$n.tgs; done
six() { local i; for i in 1 2 3 4 5 6; do [ -s /tmp/fix/gift$i.tgs ] || { say "  gift$i.tgs is missing or empty"; return 1; }; done
  [ "$(md5sum /tmp/fix/gift[1-6].tgs | cut -d' ' -f1 | sort -u | wc -l)" = 6 ]; }
export TG_OFFLINE_SEED_GIFTS=1
SIZE=1000x700
profile() { # opens the profile of Alice Cooper from the header of the chat, with accessibility on only meanwhile
  open_chats "Lab Channel" "Alice Cooper"; names on; sleep 1; tap "push button" "Alice Cooper, waiting*"; sleep 1; names off; sleep 3; }
SECS=30
# The app reads this file at its start and again when it changes, at the latest after ten seconds. It looks in the home of the account, not in $HOME.
motion() { # motion 1|0
  local home; for home in "$HOME" "$(getent passwd "$(id -u)" | cut -d: -f6)"; do
    mkdir -p "$home/.config/gtk-3.0"; printf '[Settings]\ngtk-enable-animations=%s\n' "$1" > "$home/.config/gtk-3.0/settings.ini"; done; }
SEEN="540 34 400 164" # the photo and the gifts, without the icon above the chat list that turns while the app connects
step "Round $ROUND: start with six different gifts"
motion 1
check "six different files are there" six
WARM=28 begin g$ROUND; open_chats "Lab Channel" "Alice Cooper"; pic $ROUND-0-chat; rest chat $ROUND
step "Round $ROUND: playing"
profile; pic $ROUND-1-profile; check "the gifts move" moves "gifts" $SEEN; rest playing $ROUND; pic $ROUND-2-after
step "Round $ROUND: still"
motion 0; sleep 14; pic $ROUND-3-still; check "nothing moves" still "gifts" $SEEN; rest still $ROUND
motion 1; sleep 14; check "the gifts move again" moves "gifts" $SEEN
step "Round $ROUND: offscreen"
scroll 540 550 30; sleep 3; pic $ROUND-4-offscreen; rest offscreen $ROUND
step "Round $ROUND: back at the top, then minimised"
scroll 540 550 -40; sleep 3; pic $ROUND-5-back; check "the gifts move again" moves "gifts" $SEEN
w=$(win) && xdotool windowminimize $w; rest minimised $ROUND
