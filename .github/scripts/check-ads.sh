#!/bin/bash
# Usage: bash .github/scripts/check-ads.sh <path to Kelvara.app>
# Fails unless the banner is the only ad in the built app: no rewarded gate code, no rewarded ad unit id or key.
set -euo pipefail
APP="${1:?path to Kelvara.app}"
BIN="$APP/Kelvara"
test -d "$APP" || { echo "No app bundle at $APP"; exit 1; }
test -f "$BIN" || { echo "No app binary at $BIN"; exit 1; }
test -f "$APP/Info.plist" || { echo "No Info.plist in $APP"; exit 1; }

# Sanity: the banner view's class is in the binary, so the searches below really look at the app's code.
grep -a -q "BannerAdSlot" "$BIN" || { echo "BannerAdSlot not found in $BIN: the checks below would prove nothing"; exit 1; }

# Only the banner unit key may be in Info.plist.
PLIST_TEXT=$(/usr/libexec/PlistBuddy -c "Print" "$APP/Info.plist")
KEYS=$(printf '%s\n' "$PLIST_TEXT" | { grep -oE '^[[:space:]]*[A-Za-z]+AdUnitID[[:space:]]*=' || true; } | tr -d ' =\t' | sort -u | tr '\n' ' ' | sed 's/ $//')
echo "Ad unit keys in Info.plist: ${KEYS:-none}"
[ "$KEYS" = "KVBannerAdUnitID" ] || { echo "Info.plist must carry KVBannerAdUnitID and no other ad unit key"; exit 1; }

# No rewarded gate class, no rewarded unit key, no rewarded unit id (the retired Kelvara unit 4023700908) anywhere in the app.
for BANNED in RewardedGate RewardedPolicy KVRewardedAdUnitID ADMOB_REWARDED_UNIT_ID 4023700908 1712485313; do
  if grep -r -a -q -- "$BANNED" "$APP"; then
    echo "Found '$BANNED' in $APP: the rewarded ad step must not ship"
    grep -r -a -l -- "$BANNED" "$APP" | head -5
    exit 1
  fi
done
echo "Ads check passed: the banner is the only ad in $APP"
