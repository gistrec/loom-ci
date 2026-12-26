# The two saved GIFs of the made-up account play animation.mp4: a moving test picture with a magenta border, 400 x 400.
A="738 305 114 98"; B="854 305 114 98"   # the two cells of the GIF tab
panel() { click 1058 738; sleep ${1:-1.5}; }
gifs() { click 965 675; sleep ${1:-3}; }
open_() { light 760 640 && light 1060 560; }
shut() { dark 760 640; }
both() { check "the panel is open" open_; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B; }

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
other; check "Telegram has no focus" unfocused; sleep 2; check "GIF 1 rests" still "GIF 1" $A; check "GIF 2 rests" still "GIF 2" $B; pic 04-no-focus
step "Give the focus back: the GIFs play again"
place; sleep 2; check "Telegram has the focus" focused; both; pic 05-focus-again
step "Go to the emoji tab and back at once"
place; click 850 675; sleep 1; gifs 2; both
step "Go to the emoji tab and back after eight seconds"
click 850 675; sleep 8; film 06-tab-back 733 211 352 492 3 press 965 675; sleep 1; both
step "Close the panel and open it again at once"
key Escape; sleep 0.5; check "the panel is closed" shut; pic 07-closed; panel 3; pic 08-reopened; both
step "Close the panel and open it again after eight seconds"
key Escape; check "the panel is closed" shut; sleep 8; film 09-reopens 733 211 352 492 3 press 1058 738; sleep 1; both
step "Minimise the window for eight seconds and bring it back"
w=$(win); xdotool windowminimize $w; sleep 8; xdotool windowactivate --sync $w; sleep 3; both; pic 10-restored
step "Make the window smaller, open the panel there, and make the window larger again"
xdotool windowsize $w 900 620; sleep 3; pic 11-smaller; click 858 618; sleep 3; pic 12-smaller-panel
xdotool windowsize $w 1100 740; sleep 3; light 760 640 || panel 3; both; pic 13-larger
step "Hold the mouse button on a GIF: the large preview plays"
film 14-preview 40 30 1100 740 6 press 795 354 4; sleep 1.5; pic 15-preview-closed; both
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
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
  panel; [ $round = 1 ] && gifs; rest gif-tab $round; both; pic 24-tab-round-$round
  at 795 600; key Escape; check "the panel is closed" shut; rest panel-closed $round
done
pic 25-end
