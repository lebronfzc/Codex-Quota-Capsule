#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h}"
app_dir="$project_dir/Codex 额度胶囊.app"
build_dir="$project_dir/.build"

mkdir -p "$app_dir/Contents/MacOS"
mkdir -p "$build_dir"

for arch in arm64 x86_64; do
  xcrun swiftc "$project_dir/main.swift" \
    -O \
    -target "$arch-apple-macos13.0" \
    -framework AppKit \
    -o "$build_dir/CodexQuotaCapsule-$arch"
done

lipo -create \
  "$build_dir/CodexQuotaCapsule-arm64" \
  "$build_dir/CodexQuotaCapsule-x86_64" \
  -output "$app_dir/Contents/MacOS/CodexQuotaCapsule"
cp "$project_dir/Info.plist" "$app_dir/Contents/Info.plist"
codesign --force --sign - "$app_dir" >/dev/null
echo "$app_dir"
