#!/bin/bash
# Screenshots of the debug screens and the store captures on one booted simulator. Usage: take-shots.sh <device id>
DEST="$1"
xcrun simctl boot "$DEST" || true
xcrun simctl bootstatus "$DEST" -b || true
xcrun simctl ui "$DEST" appearance dark || true
APP=$(find build/dd -name Kelvara.app -maxdepth 6 | head -1)
xcrun simctl install "$DEST" "$APP"
mkdir -p shots store
# A clean status bar (9:41, full battery and signal), as on the store listing.
xcrun simctl status_bar "$DEST" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
# The first launch imports the sample photos and applies the demo edits, so give it longer.
FIRST=1
for SHOT in $STORE_SHOTS; do
  xcrun simctl terminate "$DEST" "$BUNDLE_ID" || true
  # Editor captures are `shot-<name>`; the tool screens are opened by their own names.
  case "$SHOT" in tool*) NAME="$SHOT" ;; *) NAME="shot-$SHOT" ;; esac
  xcrun simctl launch "$DEST" "$BUNDLE_ID" -kvNoAds YES -kvScreen "$NAME" || true
  if [ "$FIRST" = "1" ]; then sleep 90; FIRST=0; else sleep 18; fi
  xcrun simctl io "$DEST" screenshot "store/$SHOT.png" || true
done
for SCREEN in $SCREENS; do
  xcrun simctl terminate "$DEST" "$BUNDLE_ID" || true
  xcrun simctl launch "$DEST" "$BUNDLE_ID" -kvNoAds YES -kvScreen "$SCREEN" || true
  sleep 14
  xcrun simctl io "$DEST" screenshot "shots/$SCREEN.png" || true
done
xcrun simctl status_bar "$DEST" clear || true
ls shots store
