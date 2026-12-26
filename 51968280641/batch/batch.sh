fixtures; pgrep Xvfb >/dev/null || display 1280x800
cd /tmp/fix; ffmpeg -loglevel error -y -f lavfi -i testsrc2=s=400x400:d=2:r=25,drawbox=c=magenta:t=14 -c:v libx264 -pix_fmt yuv420p -an -movflags +faststart animation.mp4; cd /
WARM=28 start a; WARM=9; start a; alice; shot a-chat; click 1058 738; sleep 1.5; shot b-panel; click 965 675; sleep 1; shot c-gifs1; sleep 4; shot d-gifs5; sleep 0.4; shot e-gifs6
at 800 350; sleep 1; shot f-hover; click 800 350; for i in 1 2 3 4; do shot g-send$i; done; sleep 2; shot h-sent

auto
