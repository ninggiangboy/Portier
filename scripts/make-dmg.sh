#!/bin/sh
# Packs an app into a disk image whose window shows the app next to Applications,
# ready to drag across. Finder lays the window out, so this needs a logged-in Mac;
# the first run asks for permission to control Finder.
# Usage: make-dmg.sh <app> <output.dmg>
set -eu
app="${1:?make-dmg.sh needs an app}"
dmg="${2:?make-dmg.sh needs an output file}"
scripts="$(cd "$(dirname "$0")" && pwd)"
name="$(basename "$app" .app)"
volume="/Volumes/$name"
width=660
height=400

# Finder finds the window by the name of the disk, so there can only be one.
if [ -e "$volume" ]; then
  echo "A disk named $name is already open. Eject it, then run this again." >&2
  exit 1
fi

work="$(mktemp -d)"
device=""
cleanup() {
  [ -z "$device" ] || hdiutil detach "$device" -force -quiet || true
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$work/disk/.background"
ditto "$app" "$work/disk/$name.app"
ln -s /Applications "$work/disk/Applications"
swift "$scripts/draw-dmg-background.swift" "$work/disk/.background/background.tiff" "$width" "$height"

hdiutil create -quiet -volname "$name" -srcfolder "$work/disk" -fs APFS -format UDRW "$work/draft.dmg"
device="$(hdiutil attach "$work/draft.dmg" -readwrite -noverify -noautoopen | awk '/^\/dev\// { print $1; exit }')"

# Bounds include the title bar, which is why the window is taller than the picture.
osascript - "$name" "$width" "$height" <<'APPLESCRIPT'
on run {diskName, pictureWidth, pictureHeight}
  tell application "Finder"
    tell disk diskName
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set bounds of container window to {200, 120, 200 + pictureWidth, 120 + pictureHeight + 32}
      set options to icon view options of container window
      set arrangement of options to not arranged
      set icon size of options to 128
      set text size of options to 13
      set background picture of options to file ".background:background.tiff"
      set position of item (diskName & ".app") to {180, 180}
      set position of item "Applications" to {480, 180}
      update without registering applications
      delay 1
      close
    end tell
  end tell
end run
APPLESCRIPT

# Finder writes the layout a moment after the window closes.
tries=0
until [ -s "$volume/.DS_Store" ]; do
  tries=$((tries + 1))
  if [ "$tries" -gt 20 ]; then
    echo "Finder did not save the window layout." >&2
    exit 1
  fi
  sleep 1
done

# The icon of the disk itself. Finder deletes this file if it is there during the layout.
cp "$app/Contents/Resources/AppIcon.icns" "$volume/.VolumeIcon.icns"
xcrun SetFile -a C "$volume"
sync
rm -rf "$volume/.fseventsd"

# Finder can hold on to the disk briefly after closing its window.
tries=0
until hdiutil detach "$device" -quiet; do
  tries=$((tries + 1))
  [ "$tries" -lt 10 ] || exit 1
  sleep 1
done
device=""

mkdir -p "$(dirname "$dmg")"
rm -f "$dmg"
hdiutil convert -quiet "$work/draft.dmg" -format UDZO -imagekey zlib-level=9 -o "$dmg"
