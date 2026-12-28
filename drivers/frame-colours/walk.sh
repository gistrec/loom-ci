# The colours of film frames: a video in the editor of a chat and of a story, on the screen and in the saved film.
# The bars stand still, so that one number for their picture can be compared between the two apps.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=440:d=$2 -t $2 -c:v libx264 -pix_fmt yuv420p $4 -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip smptehdbars=s=1920x1080:r=25 3 bars "-colorspace bt709 -color_range tv"; clip testsrc2=s=1920x1080:r=25 6 moving
dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
button() { tap "push button" "$1"; }
line() { tap "menu item" "$1"; }
there() { el "$@" >/dev/null; }
story() { names on; WARM=9 start a; alice; button Compose; line "New Story"; check "the story editor is open" there "push button" "Choose Media"; }
add() { button "Choose Media"; line "Choose Files…"; give $1; sleep 6; check "the video is there" there slider "Trimmed Range, *"; }
preview() { local b; b=$(el image "Story preview") || return 1; set -- $b; echo $(($1 + $3 / 10)) $(($2 + $4 * 45 / 100)) $(($3 * 8 / 10)) $(($4 / 10)); } # the middle of the film
plays() { local b; b=$(preview) && moves "the film" $b 12 0.4; }
save() { # save PICTURE FILE
  button "Save Media"; names off; check "the story is drawn into a file" dialog 900; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film can be read" ffprobe -v error $2
  note "$(ffprobe -v error -select_streams v -show_entries stream=width,height,nb_frames,color_space,color_range -of compact $2)"
  note "all pictures of the film: $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null)"
  note "colours of 4 x 8 fields after one second: $(ffmpeg -loglevel error -ss 1 -i $2 -frames:v 1 -vf scale=4:8:flags=area,format=rgb24 -f rawvideo - </dev/null | od -An -v -tu1 | tr -s ' \n' ' ')"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Open a video of a chat in the editor"
names on; WARM=9 start a; alice; button "Send media"; line "Photo Or Video"; give /tmp/send/moving.mp4; over image "Video, 1 of 1"; pic 01-send; button Edit
check "the whole video is chosen" there slider "Trimmed Range, *"; sleep 3; pic 02-editor; button Done; check "the send window is back" there "push button" Send; pic 03-back
step "Bars that stand still in a story"
story; add /tmp/send/bars.mp4; pic 10-bars; b=$(preview); check "the preview is there" [ -n "$b" ]
at 1250 790; sleep 2; for i in 1 2 3; do note "pixels of the bars: $(area $b)"; sleep 1; done; drawn "the bars" $b; zoom 11-bars-near $b
step "Save the bars"
save 12-save /tmp/bars-film.mp4
step "A moving video in a story"
story; add /tmp/send/moving.mp4; check "the video plays" plays; pic 20-moving
rest story-editor 1; rest story-editor 2; check "the video still plays" plays
step "Save the moving video"
save 21-save /tmp/moving-film.mp4; pic 22-end
