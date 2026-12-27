# One round of one side: a new account, the channel in a narrow window without the focus, so that neither the ring of "waiting for network",
# nor the shield of the chat list, nor a caret moves. The host takes the traces.
export TG_OFFLINE_SEED_MESSAGES=1 TG_OFFLINE_SEED_ONLINE=1
other() { pgrep -x xmessage >/dev/null || { xmessage -geometry 160x60+1110+20 "Another window" & sleep 1; }; xdotool search --name '^xmessage$' windowactivate --sync; sleep 0.3; }
measure() { # measure STATE : 60 seconds of raw numbers, then a trace of 30 seconds
  at 1250 790; sleep 8
  python3 /walk-lib/still.py $SIDE $ROUND $1 60 $OUT/still.jsonl
  echo "$1" > /walk/ask; for i in $(seq 300); do [ -f /walk/ask ] || break; sleep 1; done
  import -window root "$OUT/$SIDE-$ROUND-$1.jpg"; }
fixtures; display 1280x800
WARM=60 start $SIDE$ROUND; click 280 225; sleep 5; import -window root "$OUT/$SIDE-$ROUND-chat.jpg"
w=$(win); xdotool windowsize $w 480 740; sleep 3; other; sleep 10
measure open
xdotool windowminimize $w; sleep 1
xprop -id $w _NET_WM_STATE | grep -q _NET_WM_STATE_HIDDEN && echo "$SIDE $ROUND: the window is minimised" || echo "$SIDE $ROUND: NOT MINIMISED"
measure minimised
measure minimised-later
