# The two saved GIFs of the made-up account play animation.mp4: a moving test picture with a magenta border, 400 x 400.
A="738 305 114 98"; B="854 305 114 98"   # the two cells of the GIF tab
panel() { click 1058 738; sleep ${1:-1.5}; }
gifs() { click 965 675; sleep ${1:-3}; }
open_() { light 760 640 && light 1060 560; }
shut() { dark 760 640; }
both() { check "the panel is open" open_; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B; }
rests() { check "Telegram has no focus" unfocused; check "the panel is open" open_; check "GIF 1 rests" still "GIF 1" $A; check "GIF 2 rests" still "GIF 2" $B; }
back() { place; sleep ${1:-3}; check "Telegram has the focus" focused; both; }
said() { if "${@:2}"; then note "$1: yes"; else note "$1: no"; fi; } # writes down what is so, without judging
clicks() { # clicks alone|focus : whether a click on a window also gives it the focus. A user meets a click without it in a window manager that is set so.
  local own=$HOME/.config/openbox/rc.xml; mkdir -p "${own%/*}"; rm -f "$own"
  [ "$1" = focus ] || python3 - "$own" <<'P'
import re, sys
text, number = re.subn(r'<context name="Client">.*?</context>', "", open("/etc/xdg/openbox/rc.xml").read(), flags=re.S)
if number == 1: open(sys.argv[1], "w").write(text)
P
  openbox --reconfigure; sleep 1; }

step "Start the app with the sample account"
WARM=28 begin a
step "Open the chat with Alice Cooper"
WARM=9 start a; alice; pic 01-chat
step "Open the emoji panel and its GIF tab: both GIFs play"
panel; film 02-tab-opens 733 211 352 492 3 press 965 675; sleep 1; pic 03-gif-tab; both
step "The picture stays inside its cell"
check "nothing is drawn beside the cells" still "the panel under the cells" 738 405 330 240
check "nothing is drawn right of the cells" still "the panel right of the cells" 972 305 100 98
step "Give another window the focus: the GIFs rest"
other; sleep 1; pic 04-no-focus; sleep 7; rests
step "Give the focus back: the GIFs play again"
back; pic 05-focus-again
step "Take the focus away for two seconds only: the GIFs play again"
other; sleep 2; back 2
step "Open the GIF tab and take the focus away at once: the GIFs rest"
key Escape; sleep 1; panel; press 965 675; other; sleep 8; rests; pic 05-opened-without-focus; back
step "Go to the emoji tab and back at once"
place; click 850 675; sleep 1; gifs 2; both
step "Go to the emoji tab and back after eight seconds"
click 850 675; sleep 8; film 06-tab-back 733 211 352 492 3 press 965 675; sleep 1; both
step "Close the panel and open it again at once"
key Escape; sleep 0.5; check "the panel is closed" shut; pic 07-closed; panel 3; pic 08-reopened; both
step "Close the panel and open it again after eight seconds"
key Escape; check "the panel is closed" shut; sleep 8; film 09-reopens 733 211 352 492 3 press 1058 738; sleep 1; both
clicks alone
step "Close the panel while another window has the focus, and open it again within five seconds"
other; click 1058 738; open_ && click 500 600; said "the panel is closed" shut; said "Telegram has no focus" unfocused; pic 09-closed-without-focus
shut && click 1058 738; sleep 1; said "the panel is open" open_; said "Telegram has no focus" unfocused; pic 09-reopened-without-focus
place; sleep 1; open_ || panel; sleep 2; both
step "Close the panel while another window has the focus, and open it again after eight seconds"
other; click 1058 738; open_ && click 500 600; said "the panel is closed" shut; said "Telegram has no focus" unfocused; sleep 8
shut && click 1058 738; sleep 2; said "the panel is open" open_; said "Telegram has no focus" unfocused; pic 09-reopened-late-without-focus
place; sleep 1; open_ || panel; sleep 2; both
clicks focus
step "Minimise the window for eight seconds and bring it back"
w=$(win); xdotool windowminimize $w; sleep 8; xdotool windowactivate --sync $w; sleep 3; both; pic 10-restored
step "Make the window smaller, open the panel there, and make the window larger again"
xdotool windowsize $w 900 620; sleep 3; pic 11-smaller; click 858 618; sleep 3; pic 12-smaller-panel
check "GIF 1 plays in the smaller window" moves "GIF 1" 538 305 110 96; check "GIF 2 plays in the smaller window" moves "GIF 2" 654 305 110 96
check "nothing is drawn under the cells" still "the panel under the cells" 538 405 330 120; check "nothing is drawn right of the cells" still "the panel right of the cells" 772 305 100 96
xdotool windowsize $w 1100 740; sleep 3; light 760 640 || panel 3; both; pic 13-larger
step "Hold the mouse button on a GIF: the large preview plays"
film 14-preview 40 30 1100 740 6 press 795 354 4; sleep 1.5; pic 15-preview-closed; both
at 795 354; xdotool mousedown 1; sleep 3.5; check "the large preview plays" moves "the large preview" 400 300 320 300; pic 15-preview; xdotool mouseup 1; sleep 2; both
step "Open the menu of a GIF"
rclick 795 354; sleep 1; pic 16-menu; key Escape; sleep 1; light 760 640 || panel 3; both
step "Send a playing GIF: it flies into the chat"
old=$(area 200 125 220 60); film 17-flight 432 30 708 740 4 press 795 354; sleep 2; pic 18-sent
check "the panel is closed" shut; check "the chat list has a new first row" [ "$old" != "$(area 200 125 220 60)" ]
step "Send a GIF right after its tab opened"
panel; click 850 675; sleep 1; press 965 675; film 19-flight-early 432 30 708 740 4 press 911 354; sleep 2; pic 20-sent-early; check "the panel is closed" shut
step "Open the GIFs of the profile"
click 545 62; sleep 2; pic 21-profile; click 886 514; sleep 3; pic 22-profile-gifs; check "GIF 1 of the grid plays" moves "GIF 1 of the grid" 456 164 84 84; check "GIF 2 of the grid plays" moves "GIF 2 of the grid" 550 164 84 84

# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; click 280 155; sleep 10; pic 23-quiet-chat
# A step with a measurement checks nothing else, so that a failed check doesn't cost the numbers.
for round in 1 2; do
  step "Processor time at rest, round $round: the chat, and the window minimised"
  rest open $round; away
  step "Open the GIF tab for round $round"
  panel; [ $round = 1 ] && gifs; both
  step "Processor time at rest, round $round: the GIF tab"
  rest gif-tab $round
  step "Both GIFs still play after round $round, and the panel closes"
  both; pic 24-tab-round-$round; at 795 600; key Escape; check "the panel is closed" shut
  step "Processor time at rest, round $round: the panel closed"
  rest panel-closed $round
done
step "The end"
pic 25-end
