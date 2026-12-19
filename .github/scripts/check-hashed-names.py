#!/usr/bin/env python3
"""Fails when a file carries the name of another app, without spelling those names out anywhere in this repository.

Usage: python3 .github/scripts/check-hashed-names.py <file or folder> [...]

The names are stored below as SHA-256 hashes of their lowercase spelling. Every run of letters and digits in a file
(a source file, Info.plist, a strings file, or the text inside the built binary) is lowercased; every window of the
hashed lengths is hashed and compared. A "sub" name is found inside longer words too (class names, identifiers). A "word"
name is found only as a whole word, because it is also part of ordinary words.
Files that are not text are read as bytes, so the app binary and its resources are covered as well.

Skipped: .git, generated folders (Models, build, the Xcode project), and the one script that downloads the models, whose
web address is the public location of the files.
"""
import hashlib
import os
import re
import sys

HASHES = {
    # (length, hash of the lowercase name): how it is matched
    (7, "44021a000649b61c46502a95d150bf63350dc6b90f469320b42b3354964353d7"): "sub",
    (6, "c367e20f7a8420250a627f0fdafc6caed1ae17bb997b88184d57f9caaa21e14a"): "sub",
    (13, "40d4daf03eea90d47b468f4b609017ef6dc61b08d6e451ce4e79e68433548951"): "sub",
    (6, "3591d4a7786673de71a37e8cd5b207c71606991061e48397ce24fb82dde4066a"): "word",
}
LENGTHS = sorted({length for length, _ in HASHES})
SKIP_DIRS = {".git", "Models", "build", "Kelvara.xcodeproj", "SourcePackages", "DerivedData"}
SKIP_FILES = {"fetch-models.sh"}
RUN = re.compile(rb"[A-Za-z0-9]{%d,}" % min(LENGTHS))


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def findings(data: bytes):
    """Yields the (length, position) of every match in the bytes."""
    for match in RUN.finditer(data):
        run = match.group().lower()
        for length in LENGTHS:
            if len(run) < length:
                continue
            if len(run) == length:
                kind = HASHES.get((length, digest(run)))
                if kind:
                    yield length, match.start()
                continue
            for start in range(0, len(run) - length + 1):
                kind = HASHES.get((length, digest(run[start:start + length])))
                if kind == "sub":
                    yield length, match.start() + start


def files(paths):
    for path in paths:
        if os.path.isfile(path):
            yield path
            continue
        for root, dirs, names in os.walk(path):
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
            for name in names:
                if name not in SKIP_FILES:
                    yield os.path.join(root, name)


def main(paths):
    bad = 0
    count = 0
    for path in files(paths):
        try:
            data = open(path, "rb").read()
        except OSError:
            continue
        count += 1
        for length, position in findings(data):
            bad += 1
            print("%s: a name of another app (%d letters) at byte %d" % (path, length, position))
    if bad:
        sys.exit("%d match(es) in %d file(s)" % (bad, count))
    print("No names of other apps in %d file(s)" % count)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1:])
