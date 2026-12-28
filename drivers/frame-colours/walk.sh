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
step "Open a video of a chat in the editor"
names on; WARM=9 start a; alice; button "Send media"; line "Photo Or Video"; give /tmp/send/moving.mp4; over image "Video, 1 of 1"; pic 01-send; button Edit
check "the whole video is chosen" there slider "Trimmed Range, *"; sleep 3; pic 02-editor; button Done; check "the send window is back" there "push button" Send; pic 03-back
step "Bars that stand still in a story"
story; add /tmp/send/bars.mp4; pic 10-bars; b=$(preview); check "the preview is there" [ -n "$b" ]
at 1250 790; sleep 2; for i in 1 2 3; do note "pixels of the bars: $(area $b)"; sleep 1; done; drawn "the bars" $b; zoom 11-bars-near $b
step "Save the bars"
save 12-save /tmp/bars-film.mp4
note "likeness of the first film to the bars at the start: $(ffmpeg -i /tmp/bars-film.mp4 -i /tmp/send/bars.mp4 -lavfi '[0:v]crop=1080:600:0:660[a];[1:v]scale=1080:-2,crop=1080:600[b];[a][b]psnr' -frames:v 1 -f null - 2>&1 </dev/null | grep -o 'PSNR.*')"
step "A moving video in a story"
story; add /tmp/send/moving.mp4; check "the video plays" plays; pic 20-moving
step "Save the moving video"
save 21-save /tmp/moving-film.mp4
step "Save the moving video a second time"
story; add /tmp/send/moving.mp4; save 22-save /tmp/moving-again.mp4; pic 23-end
note "likeness of the two films: $(ffmpeg -i /tmp/moving-film.mp4 -i /tmp/moving-again.mp4 -lavfi psnr -f null - 2>&1 </dev/null | grep -o 'PSNR.*')"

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
