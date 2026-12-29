# Tries film in the real app: a video that plays in a chat, the whole window while the chat scrolls, and an area of odd size.
step "Start the app with the sample account"
begin film
alice; sleep 8
step "Film the whole window with a playing video"
film video 40 30 1100 740 3 sleep 2
step "Film the whole window while the chat scrolls"
film scroll 40 30 1100 740 4 scroll 780 400 -20
step "Film an odd area while another chat opens"
film chats 131 121 299 351 2 open_chats "Lab Channel"
