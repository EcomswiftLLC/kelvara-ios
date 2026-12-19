#!/usr/bin/env python3
"""Checks what the built app ships: only the libraries it uses, and only resources a feature refers to.

Usage: python3 .github/scripts/check-bundle.py <path to Kelvara.app> <path to the Sources folder>

  1. Embedded frameworks: only the two Google libraries (ads and consent).
  2. Libraries the app binary links: none of the usual third-party SDKs (analytics, crash reporting, remote config,
     social, attribution, ad mediation adapters). StoreKit may be linked only for Apple's rating prompt: the Swift
     sources must call requestReview and nothing that sells or unlocks anything.
  3. Info.plist: no keys that configure such SDKs.
  4. Every file and folder in the bundle (models, sample photos, licence list) and every item of the asset catalog is
     referred to by name from the app's sources, so nothing from another app rides along unused.
The list is printed, so the log shows what is in the app and where each item is used.
"""
import os
import plistlib
import re
import struct
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
APP, SOURCES = sys.argv[1], sys.argv[2]
problems = []

# 1. Embedded frameworks.
ALLOWED_FRAMEWORKS = {"GoogleMobileAds.framework", "UserMessagingPlatform.framework"}
frameworks_dir = os.path.join(APP, "Frameworks")
embedded = sorted(os.listdir(frameworks_dir)) if os.path.isdir(frameworks_dir) else []
print("Embedded frameworks: %s" % ", ".join(embedded) if embedded else "Embedded frameworks: none")
for name in embedded:
    if name not in ALLOWED_FRAMEWORKS:
        problems.append("embedded framework %s is not one the app uses" % name)

# 2. Linked libraries of the app binary.
FORBIDDEN = re.compile(
    r"firebase|crashlytics|facebook|fbsdk|remoteconfig|appsflyer|adjust|mixpanel|amplitude|sentry|segment|branch|"
    r"mediation|adapter|applovin|ironsource|unity|vungle|chartboost|inmobi|mintegral|pangle|bytedance|fyber|"
    r"smaato|mopub|tapjoy|revenuecat|purchases|onesignal|bugsnag|datadog|flurry",
    re.IGNORECASE,
)
binary = os.path.join(APP, "Kelvara")
data = open(binary, "rb").read()
start = 0
if data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
    wide = data[:4] == b"\xca\xfe\xba\xbf"
    count = struct.unpack_from(">I", data, 4)[0]
    for i in range(count):
        if wide:
            cpu, _s, off, _size = struct.unpack_from(">iiQQ", data, 8 + i * 32)
        else:
            cpu, _s, off, _size = struct.unpack_from(">iiII", data, 8 + i * 20)
        if cpu == 0x0100000C:
            start = off
            break
if data[start:start + 4] != b"\xcf\xfa\xed\xfe":
    sys.exit("The app binary is not a 64-bit Mach-O file")
ncmds = struct.unpack_from("<I", data, start + 16)[0]
pos = start + 32
linked = []
for _ in range(ncmds):
    cmd, size = struct.unpack_from("<II", data, pos)
    if cmd in (0xC, 0x80000018, 0x8000001F, 0x20, 0x80000023):
        name_offset = struct.unpack_from("<I", data, pos + 8)[0]
        raw = data[pos + name_offset:pos + size]
        linked.append(raw.split(b"\0")[0].decode("utf-8", "replace"))
    pos += size
print("Linked libraries (%d):" % len(linked))
for name in sorted(linked):
    print("  " + name)
uses_storekit = any("StoreKit" in name for name in linked)
for name in linked:
    if FORBIDDEN.search(name):
        problems.append("the app links %s" % name)

# The Swift sources: StoreKit only for the rating prompt.
swift_text = {}
for root, _dirs, files in os.walk(SOURCES):
    for name in files:
        if name.endswith(".swift"):
            path = os.path.join(root, name)
            swift_text[path] = open(path, encoding="utf-8", errors="replace").read()
SELLING = re.compile(
    r"SKPayment|SKProduct|SKReceipt|SKStoreProduct|Product\.products|Product\.purchase|Transaction\.(currentEntitlements|updates|all|latest)|"
    r"AppStore\.sync|SubscriptionStoreView|StoreView\(|ProductView\(|\.purchase\(",
)
for path, text in swift_text.items():
    if SELLING.search(text):
        problems.append("%s uses StoreKit to sell something" % os.path.relpath(path, SOURCES))
    if re.search(r"^\s*import\s+StoreKit", text, re.MULTILINE) and "requestReview" not in text:
        problems.append("%s imports StoreKit without using requestReview" % os.path.relpath(path, SOURCES))
if uses_storekit and not any("requestReview" in t for t in swift_text.values()):
    problems.append("StoreKit is linked but nothing asks for a rating")
print("StoreKit: %s" % ("linked, used only for requestReview" if uses_storekit else "not linked"))

# 3. Info.plist keys.
info = plistlib.load(open(os.path.join(APP, "Info.plist"), "rb"))
KEYS = re.compile(r"^(Facebook|FB[A-Z]|Firebase|GOOGLE_APP_ID|AppsFlyer|Adjust|Mixpanel|Amplitude|Sentry|Branch|OneSignal)", re.IGNORECASE)
for key in info:
    if KEYS.search(key):
        problems.append("Info.plist has the key %s" % key)

# 4. Resources and asset catalog items are used.
sources_text = "\n".join(swift_text.values())
extra_text = open(os.path.join(SOURCES, "Resources", "Info.plist"), encoding="utf-8", errors="replace").read()
project_yml = os.path.join(os.path.dirname(os.path.abspath(SOURCES)), "project.yml")
if os.path.isfile(project_yml):
    extra_text += open(project_yml, encoding="utf-8", errors="replace").read()
ALWAYS = {"Info.plist", "PkgInfo", "PrivacyInfo.xcprivacy", "Assets.car", "_CodeSignature", "Frameworks", "Kelvara",
          "embedded.mobileprovision", "Models", "Base.lproj"}
print("Bundled items and where each is used:")


def used_in(stem):
    # The debug-only screens are searched last: a Release build must not need them to explain a resource.
    for path, text in sorted(swift_text.items(), key=lambda item: "DebugScreens" in item[0]):
        if stem in text:
            return os.path.relpath(path, SOURCES)
    if stem in extra_text:
        return "Info.plist or project.yml"
    return None


def check(item, stem):
    where = used_in(stem)
    print("  %-34s %s" % (item, where or "NOT USED"))
    if not where:
        problems.append("%s is in the app but no source refers to %s" % (item, stem))


for name in sorted(os.listdir(APP)):
    if name in ALWAYS or name.startswith("AppIcon") or name == "Assets.car":
        continue
    check(name, os.path.splitext(name)[0])
models_dir = os.path.join(APP, "Models")
if os.path.isdir(models_dir):
    for name in sorted(os.listdir(models_dir)):
        check("Models/" + name, name.split(".")[0])
catalog = os.path.join(SOURCES, "Resources", "Assets.xcassets")
if os.path.isdir(catalog):
    for name in sorted(os.listdir(catalog)):
        if name.endswith((".colorset", ".imageset", ".appiconset", ".symbolset", ".dataset")):
            check("Assets.xcassets/" + name, name.rsplit(".", 1)[0])

if problems:
    print("")
    print("BUNDLE PROBLEMS (%d):" % len(problems))
    for line in problems:
        print("  " + line)
    sys.exit(1)
print("Bundle check passed: %s" % APP)
