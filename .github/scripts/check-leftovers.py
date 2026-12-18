#!/usr/bin/env python3
"""Fails when the built Release app carries leftovers from development or from other apps.

Usage: python3 .github/scripts/check-leftovers.py <path to Kelvara.app> [<folder with the build's SourcePackages>]

Three looks at the app, each limited to what the app itself owns, because the Google libraries linked into the binary
legitimately contain words such as "rewarded" and "interstitial":

  1. Bundle files: Info.plist and every text-like resource (not the binary, frameworks, models, images or fonts).
  2. Symbols: the class and function names of the Kelvara module (nm, demangled).
  3. String literals: the app binary's literal strings (otool), minus every literal that also appears in the Google
     libraries (found under SourcePackages), so only strings the app added are read.

The forbidden words are written in pieces, like in check-names.sh, so this file does not spell the old app names out.
"""
import os
import re
import subprocess
import sys

APP = sys.argv[1] if len(sys.argv) > 1 else ""
PACKAGES = sys.argv[2] if len(sys.argv) > 2 else ""
if not os.path.isdir(APP):
    sys.exit("No app bundle at %r" % APP)
BINARY = os.path.join(APP, "Kelvara")
if not os.path.isfile(BINARY):
    sys.exit("No app binary at %s" % BINARY)

# Words that must not be in anything Kelvara adds. Case-insensitive.
WORDS = [
    "reward" + "ed",
    "inter" + "stitial",
    "app" + r"[ _-]?open",
    "ad" + r"[ _-]?inspector",
    "stag" + "ing",
    "coming" + r"[ _-]?soon",
    "remote" + r"[ _-]?config",
    "feature" + r"[ _-]?flag",
    r"\bto" + "do" + r"\b",
    "fix" + "me",
    # Test switches and hidden modes that only a debug build may read.
    "kv" + "screen",
    "kv" + "seed",
    "kv" + "reset",
    "kv" + "noads",
    "kv" + "exportprobe",
    "kv" + "plain",
    # Other apps' names (same list as check-names.sh).
    "cla" + "rivo",
    "ape" + "rta",
    "photo" + "enhancer",
    r"\blus" + "tra" + r"\b",
]
GENERAL = re.compile("|".join(WORDS), re.IGNORECASE)
# "debug" is looked for on its own, but the standard debugDescription and CustomDebugStringConvertible of a Swift type
# are not debug switches.
DEBUG = re.compile(r"debug(?!description|stringconvertible)", re.IGNORECASE)


def hits(text):
    found = [m.group(0) for m in GENERAL.finditer(text)]
    found += [m.group(0) for m in DEBUG.finditer(text)]
    return found


problems = []


def report(kind, where, words, sample=""):
    problems.append((kind, where, sorted(set(w.lower() for w in words)), sample[:160]))


# 1. Bundle files.
SKIP_DIRS = {"Frameworks", "_CodeSignature", "PlugIns"}
SKIP_EXT = {".png", ".jpg", ".jpeg", ".heic", ".dng", ".car", ".ttf", ".otf", ".mp4", ".mov", ".mlmodel", ".bin", ".nib",
            ".storyboardc", ".mom", ".momd", ".dylib", ".metallib", ".lut", ".cube"}
scanned = 0
for root, dirs, files in os.walk(APP):
    dirs[:] = [d for d in dirs if d not in SKIP_DIRS and not d.endswith(".mlmodelc") and not d.endswith(".bundle")]
    for name in files:
        path = os.path.join(root, name)
        if path == BINARY or os.path.splitext(name)[1].lower() in SKIP_EXT:
            continue
        try:
            raw = open(path, "rb").read()
        except OSError:
            continue
        # Info.plist can be a binary plist: turn it back into text.
        if raw[:6] == b"bplist":
            raw = subprocess.run(["plutil", "-p", path], capture_output=True).stdout
        text = raw.decode("latin-1")
        scanned += 1
        found = hits(text)
        if found:
            report("file", os.path.relpath(path, APP), found)
print("Bundle files read: %d" % scanned)

# 2. Kelvara module symbols.
nm = subprocess.run(["nm", "-arch", "arm64", BINARY], capture_output=True, text=True)
names = []
for line in nm.stdout.splitlines():
    parts = line.split(None, 2)
    if len(parts) == 3 and "Kelvara" in parts[2]:
        names.append(parts[2])
demangled = names
if names:
    run = subprocess.run(["xcrun", "swift-demangle"], input="\n".join(names), capture_output=True, text=True)
    if run.returncode == 0 and run.stdout:
        demangled = run.stdout.splitlines()
print("Kelvara module symbols read: %d" % len(demangled))
if len(demangled) < 200:
    sys.exit("Only %d Kelvara symbols found: the symbol check would prove nothing" % len(demangled))
for text in demangled:
    found = hits(text)
    if found:
        report("symbol", text, found)


# 3. String literals added by the app.
def literals(path):
    out = set()
    for section in ("__cstring", "__objc_classname", "__objc_methname"):
        run = subprocess.run(["otool", "-arch", "arm64", "-s", "__TEXT", section, "-v", path],
                             capture_output=True, text=True, errors="replace")
        for line in run.stdout.splitlines():
            if "\t" in line:
                out.add(line.split("\t", 1)[1])
    return out


app_literals = literals(BINARY)
sdk_literals = set()
sdk_files = []
for base, _dirs, files in os.walk(PACKAGES) if PACKAGES and os.path.isdir(PACKAGES) else []:
    if "artifacts" not in base:
        continue
    for name in files:
        if name in ("GoogleMobileAds", "UserMessagingPlatform"):
            sdk_files.append(os.path.join(base, name))
for path in sdk_files:
    # Only the simulator slice that matches the app (the folder name holds "simulator").
    if "simulator" in path:
        sdk_literals |= literals(path)
print("App literals: %d, Google library literals: %d (from %d files)" % (len(app_literals), len(sdk_literals), len(sdk_files)))
if len(app_literals) < 1000:
    sys.exit("Only %d string literals found: the literal check would prove nothing" % len(app_literals))
if not sdk_literals:
    sys.exit("The Google libraries were not found under %r: their words cannot be told apart from the app's" % PACKAGES)
own = app_literals - sdk_literals
print("Literals only the app has: %d" % len(own))
for text in sorted(own):
    found = hits(text)
    if found:
        report("string", text, found)

if problems:
    print("")
    print("LEFTOVERS FOUND (%d):" % len(problems))
    for kind, where, words, sample in problems[:200]:
        print("  [%s] %s  <- %s" % (kind, (where if kind != "string" else repr(where))[:200], ", ".join(words)))
    sys.exit(1)
print("Leftover check passed: no development or other-app leftovers in %s" % APP)
