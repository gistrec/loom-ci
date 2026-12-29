set -euxo pipefail
commit=$(cat commit.txt)
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl git python3 unzip xz-utils zstd patch g++ clang-18 lld-18 llvm-18 make cmake ninja-build meson nasm perl pkg-config gperf \
  libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev fonts-inter fonts-noto-core \
  libfontconfig-dev libfreetype-dev libwayland-dev libx11-xcb-dev libxcb-randr0-dev libxcb-xfixes0-dev libxkbcommon-dev libxkbcommon-x11-dev \
  libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev libdbus-1-dev
curl --fail --silent --show-error --location -o rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init
echo '20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  rustup-init' | sha256sum --check
chmod +x rustup-init
export HOME=/root
./rustup-init -y --no-modify-path --profile minimal --default-toolchain 1.96.1
export PATH="$HOME/.cargo/bin:$PATH"
git config --global --add safe.directory '*'
git config --global url.https://github.com/.insteadOf git@github.com:
git init -q source; cd source
git remote add origin https://github.com/gistrec/telegram-macos.git
git fetch -q --depth 1 origin "$commit"
git checkout -q --detach FETCH_HEAD
[ "$(git rev-parse HEAD)" = "$commit" ]
for part in packages/Loom submodules/tlottie third-party/twidget; do git submodule update --init --recursive --force --depth 1 -- $part; done
cargo fetch --locked --manifest-path rust/app/Cargo.toml
rust/app/build.sh
ls -la rust/app/build
(cd packages/Loom/Devkit/gpui && rustup toolchain install)
(cd packages/Loom/Devkit/desktop && LOOM_HOST_AVX2=0 CARGO_PROFILE_RELEASE_LTO=false ./package.sh)
desktop=$PWD/packages/Loom/Devkit/desktop/dist/LoomDesktop/LoomDesktop; [ -x "$desktop" ] || { ls -R packages/Loom/Devkit/desktop/dist | head -30; exit 1; }
resources=$PWD/packages/LoomTelegram/Sources/LoomTelegram/Resources
set +e; failed=0
while read -r tests; do
  "$desktop" --test "$tests" --prelude "$resources/prelude.loom" --strings Telegram-Mac/en.lproj/Localizable.strings > ../test.txt 2>&1; code=$?
  tail -80 ../test.txt | cut -c1-600; echo "test $tests ended with $code"; [ $code = 0 ] || failed=1
done < ../pages.txt
exit $failed
