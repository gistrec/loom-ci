#!/bin/bash
# Makes room and installs what the build needs.
set -eux
rm -rf /host/android/* /host/dotnet/* /host/tools/*; df -h .
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl git python3 unzip xz-utils zstd patch g++ clang-18 lld-18 llvm-18 make cmake ninja-build meson nasm perl pkg-config ffmpeg gperf \
  libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev \
  libfontconfig-dev libfreetype-dev libwayland-dev libx11-xcb-dev libxcb-randr0-dev libxcb-xfixes0-dev libxkbcommon-dev libxkbcommon-x11-dev \
  libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev libdbus-1-dev libwebkit2gtk-4.1-dev
curl --fail --silent --show-error --location -o rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init
echo '20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  rustup-init' | sha256sum --check
chmod +x rustup-init
./rustup-init -y --no-modify-path --profile minimal --default-toolchain 1.96.1
echo "$HOME/.cargo/bin" >> "$GITHUB_PATH"
git config --global --add safe.directory '*'
