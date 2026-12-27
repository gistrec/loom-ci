#!/bin/bash
set -eu
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
p=packages/SharedCore/Sources/LoomSignalBridge/Portable
(echo 'import Foundation'; sed -n '/^final class MatrixRain/,$p' "$p/MatrixRain.swift") > "$out/rain.swift"
(echo 'import Foundation'; sed -n '/^final class LockdownPainter/,/^    func mask/p' "$p/LockdownPainter.swift" | sed '$d'; echo '}') > "$out/button.swift"
swiftc -O -whole-module-optimization main.swift "$out/rain.swift" "$out/button.swift" -o "$out/record"
"$out/record" > "$out/swift.txt"
if ! cmp "$out/swift.txt" rust/drawn-effects/tests/swift.txt; then
  echo RECORD; gzip -9 < "$out/swift.txt" | base64 -w 0; echo; echo END
  exit 1
fi
