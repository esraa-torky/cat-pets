#!/bin/bash
# Builds CatPets.app next to this script (runs on Apple silicon and Intel Macs, macOS 14+).
# Run again after editing CatPets.swift.
set -e
cd "$(dirname "$0")"
VERSION="1.1"
APP=CatPets.app
BUILD=.build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD"

for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos14.0" -o "$BUILD/CatPets-$arch" CatPets.swift
done
lipo -create -output "$APP/Contents/MacOS/CatPets" "$BUILD/CatPets-arm64" "$BUILD/CatPets-x86_64"

rm -rf "$BUILD/AppIcon.iconset"
"$APP/Contents/MacOS/CatPets" --icon "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>CatPets</string>
  <key>CFBundleIdentifier</key><string>local.catpets</string>
  <key>CFBundleName</key><string>Cat Pets</string>
  <key>CFBundleDisplayName</key><string>Cat Pets</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Cartoon cats for your desktop.</string>
</dict></plist>
EOF
echo "Built $APP $VERSION"
