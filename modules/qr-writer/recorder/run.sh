#!/bin/bash
set -eu
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
p=packages/PlatformServices/Sources/PlatformServices
f=packages/FoundationUtils/Sources/FoundationUtils
swiftc -O -whole-module-optimization -parse-as-library -module-name PlatformServices \
  -emit-module -emit-module-path "$out/PlatformServices.swiftmodule" \
  -emit-object "$p/QRCodeCorrection.swift" "$p/QRCodeMessage.swift" "$p/QRCodeVersion.swift" -o "$out/platform.o"
swiftc -O -whole-module-optimization -parse-as-library -module-name FoundationUtils -I "$out" \
  -emit-module -emit-module-path "$out/FoundationUtils.swiftmodule" \
  -emit-object "$f/QRCodeEncoder.swift" -o "$out/encoder.o"
swiftc -O -I "$out" main.swift "$out/platform.o" "$out/encoder.o" -o "$out/record"
"$out/record" > "$out/swift.txt"
cmp "$out/swift.txt" rust/qr-writer/tests/swift.txt
