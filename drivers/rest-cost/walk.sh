# What an app costs at rest that has seen accessibility on while a chat was opened by its name. A quiet chat, both ways in turn, each in a new start.
step "Start the app and find the group Message Lab"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 begin c; names on; WARM=20 start c; spot lab "push button" "Message Lab, *"; names off
for round in 1 2 3; do
  step "Never on, round $round"
  WARM=20 start c; click $lab; sleep 10; rest never-on $round
  step "On while the chat was opened, round $round"
  WARM=20 start c; open_chats "Message Lab"; sleep 10; rest was-on $round
done
pic 01-end
