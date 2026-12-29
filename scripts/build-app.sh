#!/bin/sh
# Builds build/Portier.app from the Swift package.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)/Portier"
app="build/Portier.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Portier"
# Makes Assets.car, plus an .icns for places that do not read it.
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 27.0 \
  --output-partial-info-plist "$(dirname "$bin")/icon.plist" --errors --output-format human-readable-text
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleIdentifier</key><string>local.portier.app</string>
<key>CFBundleName</key><string>Portier</string>
<key>CFBundleExecutable</key><string>Portier</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"

# "--install" puts it in the Applications folder, in place of the version there.
if [ "${1:-}" = "--install" ]; then
  if pgrep -xq Portier; then
    echo "Portier is running. Quit it, then run this again." >&2
    exit 1
  fi
  rm -rf "/Applications/Portier.app"
  ditto "$app" "/Applications/Portier.app"
  echo "Installed /Applications/Portier.app"
  exit 0
fi

# "--dmg <folder>" also packs it into a disk image there, ready to attach to a release.
if [ "${1:-}" = "--dmg" ]; then
  folder="${2:?--dmg needs a folder}"
  version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
  dmg="$folder/Portier-$version-macos-$(lipo -archs "$app/Contents/MacOS/Portier" | tr ' ' '-').dmg"
  scripts/make-dmg.sh "$app" "$dmg"
  echo "Packed $dmg"
  exit 0
fi

# "--run" opens the freshly built app.
if [ "${1:-}" = "--run" ]; then
  open -n "$app"
fi
