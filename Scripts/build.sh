#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/artifacts"
mkdir -p "$dest"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/agentbar.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/AgentBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
minimum="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
export CLANG_MODULE_CACHE_PATH="$scratch/modules"
cp -X Resources/AgentBar.icns LICENSE "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
binary="$app/Contents/MacOS/AgentBar"
for arch in x86_64 arm64; do
    xcrun swiftc -O -sdk "$sdk" -target "$arch-apple-macosx$minimum" -module-name AgentBar \
        Sources/*.swift -o "$scratch/AgentBar-$arch"
done
xcrun lipo -create "$scratch/AgentBar-x86_64" "$scratch/AgentBar-arm64" -output "$binary"
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures "$app"
xcrun lipo "$binary" -verify_arch x86_64 arm64
for arch in x86_64 arm64; do
    actual="$(xcrun vtool -arch "$arch" -show-build "$binary" | awk '$1 == "minos" {print $2}')"
    if [[ "$actual" != "$minimum" ]]; then
        echo "$arch requires macOS $actual, expected $minimum" >&2
        exit 1
    fi
    echo "$arch macOS $actual"
done
arm="$scratch/arm64/AgentBar.app"
ditto "$app" "$arm"
cp "$scratch/AgentBar-arm64" "$arm/Contents/MacOS/AgentBar"
codesign --force --sign - "$arm"
codesign --verify --strict "$arm"
test "$(xcrun lipo -archs "$arm/Contents/MacOS/AgentBar")" = arm64
ditto -c -k --norsrc --noextattr --noacl --keepParent "$arm" "$scratch/agentbar-arm64.zip"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$scratch/agentbar-universal.zip"
cp "$scratch/agentbar-arm64.zip" "$scratch/agentbar-universal.zip" "$dest/"
ditto "$app" "$dest/AgentBar.app"
echo "Built $dest/AgentBar.app"
