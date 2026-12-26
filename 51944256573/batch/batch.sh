fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_OFFLINE_SEED_STORIES=1; WARM=28 start s; WARM=9; start s; click 165 228; sleep 3; shot a-ring; key Escape; sleep 1; scroll 280 400 -5; sleep 1; shot b-strip; click 210 140; sleep 3; shot c-strip-open; key Right; sleep 1; shot d-next; key space; sleep 1; shot e-pause; key Escape; sleep 1; shot f-esc; click 280 160; sleep 2; shot g-archive; key Escape; sleep 1; shot h-back

auto
