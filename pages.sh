set -euxo pipefail
commit=$(cat commit.txt)
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl git python3 g++ make pkg-config perl nasm cmake zlib1g-dev libasound2-dev libglib2.0-dev libfontconfig-dev libfreetype-dev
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
cargo fetch --locked --manifest-path packages/Loom/rust/cli/Cargo.toml
set +e
tools/loom/loom help > ../help.txt; built=$?; head -60 ../help.txt
[ $built = 0 ] || exit 1
failed=0
while read -r folder; do
  tools/loom/loom check "$folder"; echo "check $folder ended with $?"
  tools/loom/loom test "$folder" > ../test.txt 2>&1; code=$?; tail -60 ../test.txt; echo "test $folder ended with $code"; [ $code = 0 ] || failed=1
done < ../pages.txt
exit $failed
