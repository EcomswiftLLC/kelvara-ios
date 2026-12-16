#!/bin/bash
# Usage: bash .github/scripts/check-names.sh <path to Kelvara.app>
# Fails if anything in the built app, the compiled models included, names another app of the developer.
set -euo pipefail
APP="${1:?path to Kelvara.app}"
test -d "$APP" || { echo "No app bundle at $APP"; exit 1; }

# Sanity: the models' description carries this app's name, so the search below really reads them.
grep -r -a -q "Converted for Kelvara from" "$APP/Models" || { echo "No model description found under $APP/Models"; exit 1; }

if grep -r -i -a -l -E 'clarivo|aperta|photoenhancer' "$APP"; then
  echo "The files above name another app"
  exit 1
fi
echo "Name check passed: $APP names only Kelvara"
