#!/bin/sh
# Runs the checks: which paths may be trashed, the trash dialog itself, then the
# scanner on a folder (default: /Applications).
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
swiftc -parse-as-library -o "$OUT/access-check" Sources/Sofitree/Access.swift Tests/access-check.swift
"$OUT/access-check"
swift build -c release --product scantool 2>&1 | tail -1
APP=$(ls Sources/Sofitree/*.swift | grep -v main.swift)
for f in scan treemap; do clang -O2 -I Sources/CScan/include -c Sources/CScan/$f.c -o "$OUT/$f.o"; done
swiftc -parse-as-library -I Sources/CScan/include -o "$OUT/trash-check" \
  $APP Tests/trash-check.swift "$OUT/scan.o" "$OUT/treemap.o"
"$OUT/trash-check"
.build/release/scantool check "${1:-/Applications}"
