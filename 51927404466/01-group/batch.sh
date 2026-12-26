fixtures; pgrep Xvfb >/dev/null || display 1280x800
start g1; grp; shot a-group; click 580 62; sleep 1.2; shot b-profile; scroll 800 500 20; shot c-profile-end
click 280 155; shot d-channel; click 580 62; sleep 1.2; shot e-channel-profile
click 403 54; sleep 1; shot f-compose; key Escape
alice; rclick 280 295; shot g-chat-menu

auto
