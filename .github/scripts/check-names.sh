#!/bin/bash
# Usage: bash .github/scripts/check-names.sh <path to Kelvara.app>
# Checks that the compiled models carry the neutral credit line ("Converted by Ecom Swift LLC from <source>") and, when the
# environment variable KELVARA_FORBIDDEN_NAMES is set (a regular expression, kept in a CI secret or a private file, not in
# this repository), that nothing in the built app matches it.
set -euo pipefail
APP="${1:?path to Kelvara.app}"
test -d "$APP" || { echo "No app bundle at $APP"; exit 1; }

# Sanity: the models' credit line was rewritten, so the search below really reads them.
grep -r -a -q "Converted by Ecom Swift LLC from" "$APP/Models" || { echo "No model credit line found under $APP/Models"; exit 1; }
if grep -r -a -q "Converted for " "$APP/Models"; then
  echo "A model still says it was converted for another app"
  exit 1
fi

if [ -n "${KELVARA_FORBIDDEN_NAMES:-}" ]; then
  if grep -r -i -a -l -E "$KELVARA_FORBIDDEN_NAMES" "$APP"; then
    echo "The files above match KELVARA_FORBIDDEN_NAMES"
    exit 1
  fi
fi
echo "Name check passed: $APP"
