# Builds the library in Rust of the Telegram app. Run inside rust/app of one side. $1 is a folder for the compiler on Linux, where the container has none.
set -euo pipefail
export PATH="$PATH:$HOME/.cargo/bin"
if [ "$(uname -s)" = Linux ]; then
    export CARGO_HOME="$1/cargo" RUSTUP_HOME="$1/rustup"
    export PATH="$CARGO_HOME/bin:$PATH"
    if ! [ -x "$CARGO_HOME/bin/rustup" ]; then
        mkdir -p "$1"
        curl --fail --silent --show-error --location --retry 3 -o "$1/rustup-init" https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init
        echo "20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  $1/rustup-init" | sha256sum --check
        chmod +x "$1/rustup-init"
        "$1/rustup-init" -y --no-modify-path --profile minimal --default-toolchain none
    fi
fi
# rustup installs the version from rust/rust-toolchain.toml at the first call. The script itself builds offline.
rustc --version --verbose
bash build.sh
