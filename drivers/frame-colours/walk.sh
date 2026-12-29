# The colours of film frames on the screen: two films that play in the video editor of a chat.
# The bars stand still, so that one number for their picture can be compared between the two apps.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=440:d=$2 -t $2 -c:v libx264 -pix_fmt yuv420p $4 -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip smptehdbars=s=1920x1080:r=25 12 bars "-colorspace bt709 -color_range tv"; clip testsrc2=s=640x360:r=25 3 moving
dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
button() { tap "push button" "$1"; }
line() { tap "menu item" "$1"; }
there() { el "$@" >/dev/null; }
edit() { # edit FILE : opens it in the video editor, and keeps the place of its picture in PICTURE
  names on; WARM=9 start a; alice; button "Send media"; line "Photo Or Video"; give $1; over image "Video, 1 of 1"; button Edit
  check "the whole video is chosen" there slider "Trimmed Range, *"; sleep 3; PICTURE=$(el "push button" Play 1); check "its picture is there" [ -n "$PICTURE" ]; }
play() { local b; b=$(mid $PICTURE); click $b; sleep 0.5; } # the button in the middle goes away while the film plays

step "Start the app with the sample account"
WARM=28 begin a
step "A video plays in the editor of a chat"
edit /tmp/send/moving.mp4; pic 01-editor; play; check "the video plays" moves "the film" $PICTURE 6 0.2; pic 02-playing
step "Bars play in the editor of a chat"
edit /tmp/send/bars.mp4; set -- $PICTURE; bars="$(($1 + $3 / 20)) $(($2 + $4 / 20)) $(($3 * 9 / 10)) $(($4 * 9 / 10))"; play
at 1250 790; sleep 1; for i in 1 2 3; do note "pixels of the bars: $(area $bars)"; sleep 0.5; done; drawn "the bars" $bars; pic 10-bars; zoom 11-bars-near $bars
check "the film plays meanwhile" moves "the time line" $(el slider "Trimmed Range, *") 4 0.3

# Processor time at rest, in the group Message Lab, where nothing moves by itself. Its place is found by its name, then the app starts anew without accessibility, which would cost processor time of its own.
titled() { local i; for i in $(seq 10); do [ "$(xdotool getwindowname "$(win)")" = "$1" ] && return 0; sleep 1; done; return 1; }
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
names on; export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; spot group "push button" "Message Lab, *"
names off; WARM=20 start c; click $group; check "the group is open" titled "Message Lab"; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
