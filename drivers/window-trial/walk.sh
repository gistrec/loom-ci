# Tries win, focused, unfocused, hidden and place on the real app: no chat, an open chat, another window, minimised, the media viewer.
seen() { # seen WHAT : every window that the window manager knows, and the one that win takes
  local w; note "$1, win: $(win 2>&1)"
  for w in $(xprop -root _NET_CLIENT_LIST | grep -oE '0x[0-9a-f]+'); do
    note "  $((w)): $(xprop -id $w _NET_WM_PID WM_CLASS WM_TRANSIENT_FOR _NET_WM_WINDOW_TYPE WM_NAME _NET_WM_NAME _NET_WM_STATE | tr '\n' ';' | cut -c1-600)"; done; }
lives() { check "the video in the chat moves" moves "the video" 830 100 260 80; }
viewer() { xdotool search --name "^Media Viewer$" 2>/dev/null | tail -1 | grep .; }
one() { [ "$(win)" = "$w" ]; }

step "Start the app with the sample account"
WARM=28 begin a; seen "no chat"; pic 01-start
step "Open the chat with Alice Cooper"
WARM=9 start a; alice; w=$(win); seen "a chat is open"; note "process of the app: $(pgrep -x Telegram.bin | tr '\n' ' ')"; pic 02-chat; lives
check "win finds one window" one; check "Telegram has the focus" focused
step "Give another window the focus and give it back"
other; sleep 1; seen "another window has the focus"; check "win finds the same window" one; check "Telegram has no focus" unfocused; pic 03-other
place; sleep 1; check "Telegram has the focus again" focused
step "Minimise the window and bring it back"
xdotool windowminimize $w; sleep 2; seen "minimised"; check "win finds the same window" one; check "it is minimised" hidden; pic 04-minimised
xdotool windowactivate --sync $w; sleep 2; check "it is not minimised" eval '! hidden'; check "Telegram has the focus" focused; pic 05-restored; lives
step "Open the media viewer from the chat"
before=$(area 200 125 220 60); click 950 180; sleep 4; seen "after a click on the video"; pic 06-viewer; check "the viewer is open" viewer; check "win finds the same window" one; note "active window: $(xdotool getactivewindow), viewer $(viewer)"
note "the chat list is covered: $([ "$before" != "$(area 200 125 220 60)" ] && echo yes || echo no)"
key Escape; sleep 2; viewer >/dev/null && note "Escape did not close the viewer" || note "Escape closed the viewer"; pic 07-escape
v=$(viewer) && { xdotool windowactivate --sync $v; sleep 1; note "active window after activation: $(xdotool getactivewindow)"; key Escape; sleep 2; }
seen "at the end of the step"; check "the viewer is closed" eval "! viewer"; check "win finds the same window" one; lives; pic 07-closed
step "Processor time at rest, minimised"
xdotool windowminimize $w; rest minimised 1; xdotool windowactivate --sync $w; sleep 2
step "The end"
pic 08-end
