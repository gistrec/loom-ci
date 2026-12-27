#!/bin/bash
set -eu
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
p=packages/PlatformServices/Sources
old=a12b576316b31f77e4b8670e3c0385fdd161de5f
git cat-file -e "$old^{commit}" 2> /dev/null ||
  git fetch --quiet --depth 1 --filter=blob:none https://github.com/TelegramMessenger/telegram-macos.git "$old"
{
  git show "$old:$p/PlatformServices/OpenTypeFont.swift"
  printf '\nenum OpenTypeFormulaFont {\n'
  git show "$old:$p/PlatformServices/OpenTypeFormulaFont.swift" | sed -n '/static func characters/,/^    func glyph(named/p' | sed '$d'
  printf '}\n'
} > "$out/OpenTypeFont.swift"
swiftc -O -whole-module-optimization -parse-as-library -module-name PathRaster \
  -emit-module -emit-module-path "$out/PathRaster.swiftmodule" \
  -emit-object $(find "$p/PathRaster" -name '*.swift') -o "$out/raster.o"
p=$p/PlatformServices
{
  printf 'import Foundation\n'
  sed -n '/^public protocol PlatformTypeface/,/^public extension PlatformServicing/p' "$p/PlatformFonts.swift" | sed '$d'
} > "$out/Fonts.swift"
swiftc -O -whole-module-optimization -module-name Record -I "$out" \
  "$p/PortablePDF.swift" "$p/PortablePDFTypeface.swift" "$p/PortablePDFFile.swift" "$p/PlatformPDF.swift" \
  "$p/PlatformColor.swift" "$p/PlatformDeflate.swift" \
  "$out/OpenTypeFont.swift" "$out/Fonts.swift" main.swift "$out/raster.o" -o "$out/record"
"$out/record" > "$out/swift.txt"
cmp "$out/swift.txt" rust/pdf-writer/tests/swift.txt
