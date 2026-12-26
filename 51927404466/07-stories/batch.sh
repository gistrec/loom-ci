fixtures; pgrep Xvfb >/dev/null || display 1280x800
TG_OFFLINE_SEED_STORIES=1 start g7; shot a-list; click 170 125; sleep 2; shot b-story; key Escape; shot c-after

auto
