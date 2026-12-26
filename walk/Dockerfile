FROM ubuntu:24.04
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends xvfb openbox xdotool xclip wmctrl x11-utils xinput imagemagick ffmpeg python3 procps file gdb \
  mesa-vulkan-drivers libasound2t64 libasound2-plugins pulseaudio dbus dbus-x11 xdg-utils xdg-user-dirs fonts-dejavu-core fonts-noto-core fonts-noto-cjk fonts-noto-color-emoji ghostscript ca-certificates zenity shared-mime-info && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8 DISPLAY=:99
