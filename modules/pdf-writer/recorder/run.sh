#!/bin/bash
set -eu
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
p=packages/PlatformServices/Sources
swiftc -O -whole-module-optimization -parse-as-library -module-name PathRaster \
  -emit-module -emit-module-path "$out/PathRaster.swiftmodule" \
  -emit-object $(find "$p/PathRaster" -name '*.swift') -o "$out/raster.o"
p=$p/PlatformServices
{
  printf 'import Foundation\nimport PathRaster\nenum OpenTypeFormulaFont {\n'
  sed -n '/static func characters/,/^    func glyph(named/p' "$p/OpenTypeFormulaFont.swift" | sed '$d'
  printf '}\n'
} > "$out/Characters.swift"
{
  printf 'import Foundation\n'
  sed -n '/^public protocol PlatformTypeface/,/^public extension PlatformServicing/p' "$p/PlatformFonts.swift" | sed '$d'
} > "$out/Fonts.swift"
swiftc -O -whole-module-optimization -module-name Record -I "$out" \
  "$p/PortablePDF.swift" "$p/PortablePDFTypeface.swift" "$p/PortablePDFFile.swift" "$p/PlatformPDF.swift" \
  "$p/PlatformColor.swift" "$p/PlatformDeflate.swift" "$p/OpenTypeFont.swift" \
  "$out/Characters.swift" "$out/Fonts.swift" main.swift "$out/raster.o" -o "$out/record"
"$out/record" > "$out/swift.txt"
cmp "$out/swift.txt" rust/pdf-writer/tests/swift.txt
