#!/bin/bash
# Builds "Network Speed Bar.app" (universal: Apple Silicon + Intel) into ./build
# Requires Xcode Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Network Speed Bar.app"
BIN="NetworkSpeedBar"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for ARCH in arm64 x86_64; do
  echo "Compiling for $ARCH..."
  swiftc -O -swift-version 5 -parse-as-library \
    -target "$ARCH-apple-macos13.0" \
    -framework AppKit -framework ServiceManagement \
    Sources/NetworkSpeedBar.swift -o "build/obj/$BIN-$ARCH"
done

lipo -create "build/obj/$BIN-arm64" "build/obj/$BIN-x86_64" -output "$APP/Contents/MacOS/$BIN"
cp Info.plist "$APP/Contents/Info.plist"

# App icon: build a fresh .icns from the 1024px PNG with Apple's own tools,
# falling back to the prebuilt Assets/AppIcon.icns if that fails.
ICONSET="build/obj/AppIcon.iconset"
mkdir -p "$ICONSET"
if (
  for s in 16 32 128 256 512; do
    sips -z $s $s Assets/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d Assets/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
) 2>/dev/null; then
  echo "Icon built from Assets/icon-1024.png"
else
  cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  echo "Using prebuilt Assets/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Optional: VERSION=1.2.0 ./build.sh  (CI sets this from the git tag)
if [ -n "${VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  echo "Version set to $VERSION"
fi

# Ad-hoc signature so macOS will run it locally
codesign --force --deep --sign - "$APP"
rm -rf build/obj

echo ""
echo "Built $APP"
echo "Install:  cp -R \"$APP\" /Applications/ && open \"/Applications/Network Speed Bar.app\""
