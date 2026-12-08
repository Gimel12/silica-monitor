#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

app="build/Silica.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="$(uname -m)-apple-macos14.0"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
swift_flags=()
if (( ${sdk_version%%.*} >= 26 )); then
    swift_flags+=(-D SILICA_LIQUID_GLASS)
fi
objects=()
for source in Sources/*.c; do
    object="build/${source:t:r}.o"
    xcrun clang -O2 -target "$target" -isysroot "$sdk" \
        -Wall -Wextra -Werror -c "$source" -o "$object"
    objects+=("$object")
done

xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "$target" \
    -sdk "$sdk" -import-objc-header Sources/SilicaBridge.h \
    "${swift_flags[@]}" Sources/*.swift "${objects[@]}" -framework IOKit -framework CoreFoundation -lIOReport \
    -o "$app/Contents/MacOS/Silica"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns Licenses/macmon-MIT.txt "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --identifier net.nexgencompute.silica "$app"
codesign --verify --strict --verbose=1 "$app"
echo "Built $app"
