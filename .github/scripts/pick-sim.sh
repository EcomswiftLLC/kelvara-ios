#!/bin/bash
# Prints the UDID of a simulator for one of the QA device classes, creating it on the newest iOS runtime when the
# runner has no such device yet. Usage: pick-sim.sh small-iphone|large-iphone|ipad-mini|ipad-13
set -euo pipefail
case "$1" in
  small-iphone) CANDIDATES=("iPhone SE (3rd generation)" "iPhone 13 mini" "iPhone 12 mini" "iPhone 16e" "iPhone 17e") ;;
  large-iphone) CANDIDATES=("iPhone 17 Pro Max" "iPhone 16 Pro Max" "iPhone 16 Plus") ;;
  ipad-mini) CANDIDATES=("iPad mini (A17 Pro)" "iPad mini (6th generation)") ;;
  ipad-13) CANDIDATES=("iPad Pro 13-inch (M5)" "iPad Pro 13-inch (M4)" "iPad Air 13-inch (M3)" "iPad Air 13-inch (M2)") ;;
  *) echo "unknown device class $1" >&2; exit 2 ;;
esac

RUNTIME=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform", "iOS") == "iOS" and r.get("isAvailable", True)]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(rs[-1]["identifier"] if rs else "")
')
DEVICES_JSON=$(xcrun simctl list devices available -j)
TYPES_JSON=$(xcrun simctl list devicetypes -j)

for NAME in "${CANDIDATES[@]}"; do
  # An existing device on the newest runtime first, then on any runtime.
  UDID=$(echo "$DEVICES_JSON" | python3 -c '
import json, sys
name, runtime = sys.argv[1], sys.argv[2]
devs = json.load(sys.stdin)["devices"]
for rt in [runtime] + sorted(devs, reverse=True):
    for d in devs.get(rt, []):
        if d["name"] == name and d.get("isAvailable", True):
            print(d["udid"]); sys.exit()
' "$NAME" "$RUNTIME")
  if [ -n "$UDID" ]; then echo "$UDID"; echo "Using existing $NAME ($UDID)" >&2; exit 0; fi
  TYPE=$(echo "$TYPES_JSON" | python3 -c '
import json, sys
for t in json.load(sys.stdin)["devicetypes"]:
    if t["name"] == sys.argv[1]:
        print(t["identifier"]); break
' "$NAME")
  if [ -n "$TYPE" ] && [ -n "$RUNTIME" ]; then
    if UDID=$(xcrun simctl create "QA $NAME" "$TYPE" "$RUNTIME" 2>/dev/null); then
      echo "$UDID"; echo "Created $NAME on $RUNTIME ($UDID)" >&2; exit 0
    fi
  fi
done
echo "No simulator available for $1" >&2
exit 1
