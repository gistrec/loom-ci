# The group Message Lab of the made-up account has a message with the reactions thumbs up and fire. Their picture is photo.png of the sample folder.
export TG_OFFLINE_SEED_MESSAGES=1
mkdir -p /tmp/empty
look() { zoom "$1" 470 610 260 100; check "the first reaction shows something" drawn "the place of the first emoji" 500 677 22 20; check "the second reaction shows something" drawn "the place of the second emoji" 576 677 20 20; }

step "Start the app with the sample account and an empty sample folder, so that the pictures of the reactions never arrive"
export SAMPLE=/tmp/empty; WARM=28 begin a
step "Open the group Message Lab"
WARM=9 start a; click 280 155; sleep 3; pic 01-message-lab
step "Look at the two reactions under the last message"
look 02-reactions
step "Look again after ten seconds"
sleep 10; look 03-after-ten-seconds
step "Switch to another chat and back"
click 280 225; sleep 2; click 280 155; sleep 2; at 900 300; look 04-back
step "Click the first reaction to make it mine"
click 505 687; sleep 1.5; at 900 300; sleep 0.5; pic 05-clicked; zoom 06-clicked 470 610 260 100
check "the reaction shows something" drawn "the place of the emoji" 500 677 22 20
step "Scroll to the first messages and rest the pointer on a link"
scroll 800 400 -60; sleep 1; at 691 209; sleep 2.5; pic 07-link
step "Start with the night theme"
stop; WARM=9 start a --night; click 280 225; sleep 1; click 280 155; sleep 3; pic 08-night
step "Start with the picture in the sample folder, open the group and wait"
export SAMPLE=/tmp/fix; WARM=28 start b; WARM=9 start b; film 09-picture-arrives 470 610 260 100 8 press 280 155; sleep 5; at 900 300; pic 10-with-picture
check "the first reaction shows something" drawn "the place of the first emoji" 500 677 22 20

# Processor time at rest, with the reactions in sight and their pictures missing. What else moves is out of the way: TG_OFFLINE_SEED_ONLINE stops
# the ring of "waiting for network" (for the first start of an account only), the narrow window hides the chat list with its turning shield, and without the focus no caret blinks.
step "Start a new account that counts as connected, with the empty sample folder, open the group in a narrow window and wait until it is quiet"
export SAMPLE=/tmp/empty TG_OFFLINE_SEED_ONLINE=1; WARM=60 start c; click 280 155; sleep 5
w=$(win); xdotool windowsize $w 480 740; sleep 3; other; sleep 10; pic 11-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  other; check "Telegram has no focus" unfocused; rest open $round
  xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2
done
pic 12-end
