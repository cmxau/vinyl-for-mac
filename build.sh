#!/bin/sh
# Builds build/Vinyl.app. Needs only the Command Line Tools.
set -eu
cd "$(dirname "$0")"
app=build/Vinyl.app
version=${VERSION:-$(cat VERSION)}
case $version in
    *[!0-9.]* | "") echo "VERSION must look like 1.2.0, not '$version'" >&2; exit 1 ;;
esac
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Resources/textures Resources/AppIcon.icns Resources/painting.webp Resources/*.metal "$app/Contents/Resources/"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift Sources/Render/*.swift -o "$app/Contents/MacOS/Vinyl"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.vinyl</string>
<key>CFBundleName</key><string>Vinyl</string>
<key>CFBundleExecutable</key><string>Vinyl</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<!-- Hand freed memory back to the system at once instead of holding it for reuse. -->
<key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>1</string></dict>
<key>NSAppleEventsUsageDescription</key><string>Vinyl reads the current track and album art from Spotify and Apple Music.</string>
</dict></plist>
EOF
# The scene plates are path-traced on this Mac's GPU, once; later builds reuse them.
for set in room-1 room-2 room-3 top-1 top-2 top-3; do
    view=${set%-*} player=${set#*-}
    out="build/plates/p$player-$view"
    if [ ! -f "$out/.done" ] || [ -n "$(find Sources/Render Resources/tracer.metal Resources/textures -newer "$out/.done")" ]; then
        echo "Rendering scene: $view view, player $player..."
        mkdir -p "$out"
        "$app/Contents/MacOS/Vinyl" --render "$PWD/$out" "$view" "$player" "${PLATE_WIDTH:-2400}" "${PLATE_SAMPLES:-256}"
        touch "$out/.done"
    fi
done
cp -R build/plates "$app/Contents/Resources/plates"
rm "$app/Contents/Resources/tracer.metal"  # only for rendering
"$app/Contents/MacOS/Vinyl" --pack "$app/Contents/Resources"
strip -x "$app/Contents/MacOS/Vinyl"
# Hardened runtime keeps other programs from injecting code into Vinyl and borrowing its permission to control
# the music apps and browsers. Under it, sending Apple events needs this entitlement.
cat > build/vinyl.entitlements <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.automation.apple-events</key><true/>
</dict></plist>
EOF
codesign --force --sign - --options runtime --entitlements build/vinyl.entitlements "$app"
"$app/Contents/MacOS/Vinyl" --selftest
echo "Built $app"
