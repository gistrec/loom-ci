# What the profile shows, step by step, and why Loom gives a page back. Measures nothing.
# rounds: 1
# The six files stand in the app itself, each has 180 pictures at 60 a second. The seed reads them as gift1.tgs to gift6.tgs.
n=0; for name in diamond ton_gift_blue ton_gift_green ton_gift_red premium_gift_3 premium_gift_12; do
  n=$((n + 1)); file=$(find /app/Telegram -name "$name.tgs" | head -1); [ -n "$file" ] && cp "$file" /tmp/fix/gift$n.tgs; done
export TG_OFFLINE_SEED_GIFTS=1
SIZE=1000x700
profile() { # opens the profile of Alice Cooper from the header of the chat, with accessibility on only meanwhile
  open_chats "Lab Channel" "Alice Cooper"; names on; sleep 1; tap "push button" "Alice Cooper, waiting*"; sleep 1; names off; sleep 3; }
export TG_RUST_UI_LOG=$OUT/rust-ui.log
step "Start"
WARM=28 begin a; pic 01-start
step "Six gifts around the photo"
profile; pic 02-profile; names on; names tree > "$OUT/tree.txt"; names off; film 03-gifts 40 30 1000 400 6 sleep 5
step "Scrolled away and back"
scroll 540 550 5; pic 04-a-little; scroll 540 550 30; pic 05-away; scroll 540 550 -40; pic 06-back
step "The same person with a colour and a pattern"
export TG_OFFLINE_SEED_PATTERN=1; WARM=28 start b; profile; pic 07-pattern; film 08-pattern 40 30 1000 400 6 scroll 540 550 6; pic 09-end
cut -f1-6 "$OUT/rust-ui.log" 2>/dev/null | sort | uniq -c | sort -rn | head -60 | cut -c1-300
