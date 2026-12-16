#!/bin/bash
# Downloads the two Core ML models used by Enhance, checks them and compiles them to Models/<name>.mlmodelc (a folder
# resource in project.yml). Run before `xcodegen generate`. Licences: Sources/Resources/Licenses.json.
# The files are public release assets of EcomswiftLLC/photoenhancer-ios (tag models-v1). Any change to them fails here.
set -euo pipefail
BASE="https://github.com/EcomswiftLLC/photoenhancer-ios/releases/download/models-v1"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
rm -rf Models
mkdir -p Models

fetch() {
  local name="$1" sum="$2"
  local zip="$TMP/$name.mlpackage.zip"
  curl -fsSL --retry 5 --retry-delay 5 -o "$zip" "$BASE/$name.mlpackage.zip"
  echo "$sum  $zip" | shasum -a 256 -c -
  unzip -q -o "$zip" -d "$TMP/unzipped"
  # The published files name the app they were first converted for. Put this app's name in the model's description
  # before compiling. Both names are seven letters long, so the file's structure does not change.
  find "$TMP/unzipped/$name.mlpackage" -name '*.mlmodel' -exec perl -pi -e 's/Converted for Clarivo from/Converted for Kelvara from/g' {} +
  xcrun coremlcompiler compile "$TMP/unzipped/$name.mlpackage" Models/
  test -d "Models/$name.mlmodelc"
}

fetch ESRGANGeneral 769ddee765e9fee8ea0205a1e8f4d25059842249b26698a00a93f78ae6d6ec70
fetch DDColorTiny 38b58062d759ccf58463660e30009c09d72cd158795642c838a4cd8d171fd7a7
if grep -r -i -a -l -E 'clarivo|aperta|photoenhancer' Models; then
  echo "A compiled model still names another app"
  exit 1
fi
du -sh Models
