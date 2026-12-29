# The colours of film frames: a video in the editor of a chat and of a story, on the screen and in the saved film.
# The bars stand still, so that one number for their picture can be compared between the two apps.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=440:d=$2 -t $2 -c:v libx264 -pix_fmt yuv420p $4 -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip smptehdbars=s=1920x1080:r=25 3 bars "-colorspace bt709 -color_range tv"; clip testsrc2=s=640x360:r=25 3 moving
dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
button() { tap "push button" "$1"; }
line() { tap "menu item" "$1"; }
there() { el "$@" >/dev/null; }
story() { names on; WARM=9 start a; alice; button Compose; line "New Story"; check "the story editor is open" there "push button" "Choose Media"; sleep 3; } # it slides in, and a click meanwhile opens no menu
add() { button "Choose Media"; line "Choose Files…"; give $1; sleep 6; check "the video is there" there slider "Trimmed Range, *"; }
preview() { local b; b=$(el image "Story preview") || return 1; set -- $b; echo $(($1 + $3 / 10)) $(($2 + $4 * 45 / 100)) $(($3 * 8 / 10)) $(($4 / 10)); } # the middle of the film
plays() { local b; b=$(preview) && moves "the film" $b 40 1; } # for 40 seconds, because this build may need some until the film starts
save() { # save PICTURE FILE
  button "Save Media"; names off; check "the story is drawn into a file" dialog 900; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film can be read" ffprobe -v error $2
  note "$(ffprobe -v error -select_streams v -show_entries stream=width,height,nb_frames,color_space,color_range -of compact $2)"
  note "all pictures of the film: $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null), the first one: $(ffmpeg -loglevel error -i $2 -map 0:v -frames:v 1 -f md5 - </dev/null)"
  note "colours of 4 x 8 fields after one second: $(ffmpeg -loglevel error -ss 1 -i $2 -frames:v 1 -vf scale=4:8:flags=area,format=rgb24 -f rawvideo - </dev/null | od -An -v -tu1 | tr -s ' \n' ' ')"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Play a video in the editor of a chat"
names on; WARM=9 start a; alice; button "Send media"; line "Photo Or Video"; give /tmp/send/moving.mp4; over image "Video, 1 of 1"; button Edit
check "the whole video is chosen" there slider "Trimmed Range, *"; sleep 3; pic 02-editor; names tree; note "tree above"
click 640 330; for i in 1 2 3 4 5 6; do note "after a click in the middle $(area 200 100 200 200) $(area 420 420 200 60)"; sleep 0.5; done; pic 03-played; names tree
click 640 330; sleep 2; pic 04-again
step "A film in New Story"
story; add /tmp/send/moving.mp4; names tree; pic 05-story; sleep 5; button Play; sleep 2; pic 06-story-play
button "Choose Media" || true; names tree; pic 07-story
