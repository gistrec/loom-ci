fixtures; pgrep Xvfb >/dev/null || display 1280x800
start g8; PAUSE=1.3; click 380 730; click 440 60; sleep 1; shot a-edit
click 250 517; click 800 160; shot b-passcode; click 460 62; click 800 202; shot c-hidden; click 460 62; click 800 120; shot d-twostep
click 250 558; click 800 120; sleep 2; shot e-storage; click 460 62; click 800 160; shot f-network
click 250 435; click 800 723; shot g-shortcuts; click 170 60; sleep 1; shot h-qr

auto
