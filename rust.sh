# Builds the Rust library of a staged engine. Run inside the engine's folder, because of its .cargo/config.toml.
set -euo pipefail
export CARGO_HOME="$PWD/../cargo" RUSTUP_HOME="$PWD/../rustup"
curl --fail --silent --show-error --location -o ../rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/x86_64-unknown-linux-gnu/rustup-init
echo '20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c  ../rustup-init' | sha256sum --check
chmod +x ../rustup-init
../rustup-init -y --no-modify-path --profile minimal --default-toolchain "${RUST_VERSION:-1.96.1}"
export PATH="$CARGO_HOME/bin:$PATH"
cargo build --release --manifest-path native/Cargo.toml
