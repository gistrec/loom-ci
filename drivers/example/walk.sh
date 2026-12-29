# An example, and the trial of the shared walk code: chats, a menu, the media viewer and the rest measurement, everything found by role and text.
# rounds: 1
there() { el "$@" >/dev/null; }
chat_open() { there "push button" "$1, waiting*"; } # the header of the open chat
# The viewer is a window of its own. win stays with the main window.
viewer() { local w; for w in $(xdotool search --name '^Media Viewer$' 2>/dev/null); do echo $w; return 0; done; return 1; }
viewer_opens() { local i; for i in $(seq 20); do viewer >/dev/null && return 0; sleep 0.5; done; return 1; }
viewer_closes() { local i; for i in $(seq 20); do viewer >/dev/null || return 0; sleep 0.5; done; return 1; }

step "Start the app with the sample account"
WARM=28 begin a; pic 01-start
step "Open chats by their names, with accessibility off"
WARM=9 start a; check "accessibility is off" [ "$(names state)" = off ]; grp; pic 02-group; alice; pic 03-alice; check "accessibility is off again" [ "$(names state)" = off ]
step "Open chats by their names, with accessibility on"
names on; WARM=9 start a; grp; pic 04-group; alice; check "the chat with Alice Cooper is open" chat_open "Alice Cooper"; pic 05-alice
step "Open the menu of the paperclip and close it"
tap "push button" "Send media"; check "the menu has the line Photo Or Video" there "menu item" "Photo Or Video"; pic 06-menu; key Escape; check "the menu is closed" gone "menu item" "Photo Or Video"
step "Open the video in the viewer and close it"
b=$(el panel "Your video, *") && set -- $b && click $(($1 + $3 - 150)) $(($2 + $4 / 2)); check "the viewer is open" viewer_opens; sleep 2; pic 07-viewer
w=$(viewer) && xdotool windowactivate --sync $w; key Escape; check "the viewer is closed" viewer_closes; pic 08-closed
# How much an app costs that has once seen accessibility on: the same chat, opened without it and then with grp.
step "Processor time at rest, in an app that never saw accessibility on"
spot lab "push button" "Lab Group, *"; names off; WARM=20 start a; click $lab; pic 10-group; rest open 1; w=$(win) && xdotool windowminimize $w; rest minimised 1
step "Processor time at rest, in an app that saw it while grp opened the chat"
WARM=20 start a; grp; pic 11-group; rest open-after-grp 1
step "The end"
pic 09-end
