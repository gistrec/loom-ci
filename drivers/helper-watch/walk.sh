# Stickers, pictures, films and documents are read by helper processes. This walk uses them, lets them end and start again, and measures the app at rest.
export TG_OFFLINE_SEED_MESSAGES=1 TG_OFFLINE_SEED_ONLINE=1
helpers() { pgrep -a . | grep -oE '/app/Telegram/[A-Za-z]+Service' | sed 's|.*/||' | sort | uniq -c | awk '{printf "%s ", $2}'; }
running() { pgrep -f "/app/Telegram/$1\$" >/dev/null; }

step "Start the app with a new sample account"
WARM=60 begin a; pic 01-start
step "Open a channel, the group with a picture, and the saved messages with files, a film and a GIF"
click 280 225; sleep 2; pic 02-channel
click 280 295; sleep 3; pic 03-group
click 280 435; sleep 5; pic 04-saved; note "helpers: $(helpers)"
check "the helper of the pictures runs" running ImageDecodeService
check "the helper of the films runs" running MediaDecodeService
check "the film or the GIF plays" moves "the messages" 470 100 640 580
step "End the helper of the films by force and open the messages again"
pkill -9 -f '/app/Telegram/MediaDecodeService$'; sleep 2; click 280 225; sleep 2; click 280 435; sleep 6; pic 05-after-the-end; note "helpers: $(helpers)"
check "the helper of the films runs again" running MediaDecodeService
check "the film or the GIF plays" moves "the messages" 470 100 640 580

# Processor time at rest. TG_OFFLINE_SEED_ONLINE stops the ring of "waiting for network" (for the first start of an account only),
# the narrow window hides the chat list with its turning shield, and without the focus no caret blinks.
step "Start a new account, open the channel in a narrow window and wait until it is quiet"
WARM=60 start c; click 280 225; sleep 5
w=$(win); xdotool windowsize $w 480 740; sleep 3; other; sleep 10; pic 06-quiet; note "helpers: $(helpers)"
for round in 1 2; do
  step "Processor time at rest, round $round"
  other; check "Telegram has no focus" unfocused; rest open $round
  xdotool windowminimize $w; rest minimised $round; note "helpers: $(helpers)"; xdotool windowactivate --sync $w; sleep 2
done
pic 07-end
