#!/usr/bin/env python3
"""Fails when the built Release app carries leftovers from development.

Usage: python3 .github/scripts/check-leftovers.py <path to Kelvara.app> [<folder with the build's SourcePackages>]

Three looks at the app, each limited to what the app itself owns, because the Google libraries linked into the binary
legitimately contain words such as "rewarded" and "interstitial":

  1. Bundle files: Info.plist and every text-like resource (not the binary, frameworks, models, images or fonts).
  2. Symbols: the class and function names of the Kelvara module (nm, demangled).
  3. String literals: the app binary's literal strings (otool), minus every literal that also appears in the Google
     libraries (found under SourcePackages), so only strings the app added are read.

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

import plistlib

try:
    platform = plistlib.load(open(os.path.join(APP, "Info.plist"), "rb")).get("DTPlatformName", "")
except Exception:
    platform = ""
is_simulator = platform == "iphonesimulator" or (not platform and "simulator" in APP.lower())

# Words that must not be in anything Kelvara adds. Case-insensitive.
WORDS = [
    "rewarded",
    "interstitial",
    r"app[ _-]?open",
    r"ad[ _-]?inspector",
    "staging",
    r"coming[ _-]?soon",
    r"remote[ _-]?config",
    r"feature[ _-]?flag",
    r"\btodo\b",
    "fixme",
]
GENERAL = re.compile("|".join(WORDS), re.IGNORECASE)
# Test switches (launch arguments) that only a debug build may read. They are looked for in strings and files, not in
# symbol names: the app has an ordinary SwiftUI modifier called kvScreen().
FLAGS = re.compile("kv(screen|seed|reset|noads|exportprobe|plain)", re.IGNORECASE)
# Words that would show the app sells, unlocks or hides something, and web addresses of test or staging servers. Looked for
# in strings and files, not in symbol names (the app calls NSLock.unlock() and links Combine, whose names contain such words).
STRING_WORDS = re.compile(
    "|".join([
        r"\bmock",
        r"unlock(ed|ing)?[ _-]?(pro|premium|plus|feature|features|everything|all|full|export|exports)",
        r"bypass",
        r"paywall",
        r"subscription",
        r"review[ _-]?mode",
        r"https?://[^\s\"'<>]*(staging|stage\.|stg\.|\.test\b|localhost|127\.0\.0\.1|ngrok|example\.(com|org|net)|\.local\b|192\.168\.|://10\.)",
    ]),
    re.IGNORECASE,
)
# "debug" is looked for on its own, but the standard debugDescription and CustomDebugStringConvertible of a Swift type
# are not debug switches.
DEBUG = re.compile(r"debug(?!description|stringconvertible)", re.IGNORECASE)


def hits(text, flags=True):
    found = [m.group(0) for m in GENERAL.finditer(text)]
    if flags:
        found += [m.group(0) for m in FLAGS.finditer(text)]
        found += [m.group(0) for m in STRING_WORDS.finditer(text)]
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
    if is_simulator:
        sys.exit("Only %d Kelvara symbols found: the symbol check would prove nothing" % len(demangled))
    # An archived device build has its local symbols stripped; the string and file checks below still run.
    print("WARNING: only %d Kelvara symbols (the archive is stripped): symbol check skipped" % len(demangled))
for text in demangled:
    found = hits(text, flags=False)
    if found:
        report("symbol", text, found)


# 3. String literals added by the app.
# Read straight from the Mach-O file (no otool, whose output differs between Xcode versions): the arm64 slice of a
# universal file, and every object of a static library.
import struct

SECTIONS = {b"__cstring", b"__objc_classname", b"__objc_methname"}


def macho_strings(data, base, out):
    """Adds the strings of the wanted sections of the 64-bit Mach-O that starts at data[base:]."""
    if data[base:base + 4] != b"\xcf\xfa\xed\xfe":
        return
    ncmds = struct.unpack_from("<I", data, base + 16)[0]
    pos = base + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, pos)
        if cmd == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from("<I", data, pos + 64)[0]
            sect = pos + 72
            for _ in range(nsects):
                name = data[sect:sect + 16].split(b"\0")[0]
                length, offset = struct.unpack_from("<QI", data, sect + 40)
                if name in SECTIONS and offset:
                    chunk = data[base + offset:base + offset + length]
                    for piece in chunk.split(b"\0"):
                        if piece:
                            out.add(piece.decode("utf-8", "replace"))
                sect += 80
        pos += size


def archive_members(data, base, end):
    pos = base + 8
    while pos + 60 <= end:
        header = data[pos:pos + 60]
        name = header[:16].decode("latin-1")
        length = int(header[48:58].decode("latin-1").strip() or 0)
        start = pos + 60
        if name.startswith("#1/"):
            start += int(name[3:].strip())
        yield start
        pos += 60 + length + (length % 2)


def literals(path):
    out = set()
    data = open(path, "rb").read()
    slices = []  # (start, end)
    if data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        wide = data[:4] == b"\xca\xfe\xba\xbf"
        count = struct.unpack_from(">I", data, 4)[0]
        for i in range(count):
            if wide:
                cpu, _sub, off, size = struct.unpack_from(">iiQQ", data, 8 + i * 32)
            else:
                cpu, _sub, off, size = struct.unpack_from(">iiII", data, 8 + i * 20)
            if cpu == 0x0100000C:  # arm64
                slices.append((off, off + size))
    else:
        slices.append((0, len(data)))
    for start, end in slices:
        if data[start:start + 8] == b"!<arch>\n":
            for member in archive_members(data, start, end):
                macho_strings(data, member, out)
        else:
            macho_strings(data, start, out)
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
    # Only the slice that matches the app: the simulator one, or the device one (folder ios-arm64, no "simulator").
    if ("simulator" in path) == is_simulator:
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
