# A wrong step file: the second round leaves a state out. The run has to end red for that, and for nothing else.
# rounds: 2
# minutes: 4
SECS=10
step "Round $ROUND: a chat"
WARM=20 begin b$ROUND; open_chats "Lab Channel" "Alice Cooper"; rest chat
[ $ROUND = 2 ] || rest quiet
