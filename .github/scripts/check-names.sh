#!/bin/bash
# Usage: bash .github/scripts/check-names.sh <path to Kelvara.app>
# Fails if anything in the built app, the compiled models included, carries a name from the forbidden list below.
set -euo pipefail
APP="${1:?path to Kelvara.app}"
test -d "$APP" || { echo "No app bundle at $APP"; exit 1; }

# Sanity: the models' description carries this app's name, so the search below really reads them.
grep -r -a -q "Converted for Kelvara from" "$APP/Models" || { echo "No model description found under $APP/Models"; exit 1; }

# The forbidden names are written in pieces so that this file does not spell them out.
FORBIDDEN="cla""rivo|ape""rta|photo""enhancer"

if grep -r -i -a -l -E "$FORBIDDEN" "$APP"; then
  echo "The files above carry a forbidden name"
  exit 1
fi
echo "Name check passed: $APP names only Kelvara"
