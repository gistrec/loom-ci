#!/bin/sh
set -eu
F=packages/PlatformServices/Sources/PlatformWindows/WindowsClipboardFormat.swift
{
  echo 'import Foundation'
  echo 'public enum WindowsClipboardCodec {'
  sed -n '/static let maxPayloadBytes/p; /static let maxImage/p; /static let dibHeaderBytes/p' $F
  sed -n '/static func dibPixelByteCount/,/^    static func isAllowedClipboardFilePath/p' $F | sed '$d'
  sed -n '/private struct ChannelMask/,/^    private static func appendValidatedPath/p' $F | sed '$d'
  sed -n '/private static func premultiply/,$p' $F
} > Codec.swift
swiftc -O -wmo Codec.swift main.swift -o record
cd rust
cargo run --release -p telegram-clipboard-pictures --example cases | ../record > answers.txt
cmp answers.txt clipboard-pictures/tests/swift/answers.txt
