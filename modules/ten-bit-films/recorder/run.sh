#!/bin/bash
set -eu
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
file=packages/MediaDecodeXPC/Sources/MediaDecodeServer/Portable/PortableMediaDecodeService.swift
(echo 'enum PortableMediaDecoder {'; sed -n '/^    static func eightBits/,$p' "$file") > "$out/decoder.swift"
swiftc -O -whole-module-optimization main.swift "$out/decoder.swift" -o "$out/record"
"$out/record" > "$out/depth.txt"
cmp "$out/depth.txt" rust/frame-pixels/tests/depth.txt
