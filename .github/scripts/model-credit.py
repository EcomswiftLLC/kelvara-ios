#!/usr/bin/env python3
"""Rewrites the credit line in a Core ML model's metadata so it says who converted it.

Usage: python3 .github/scripts/model-credit.py <model.mlmodel> [...]

The published model files carry, in the author field of their metadata, "Converted for <app name> from <source repository
and weights>". The app name there is not this app's, so the sentence becomes "Converted by Ecom Swift LLC from <source
repository and weights>". Everything else is kept as it is: the original model name (short description), the licence
and the source. The file is a protobuf message, so the new length is written properly instead of patching bytes.
"""
import re
import sys


def read_varint(data, i):
    result = shift = 0
    while True:
        byte = data[i]
        i += 1
        result |= (byte & 0x7F) << shift
        shift += 7
        if not byte & 0x80:
            return result, i


def write_varint(n):
    out = bytearray()
    while True:
        byte = n & 0x7F
        n >>= 7
        if n:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def parse(data):
    i, fields = 0, []
    while i < len(data):
        key, i = read_varint(data, i)
        number, wire = key >> 3, key & 7
        if wire == 0:
            value, i = read_varint(data, i)
        elif wire == 2:
            size, i = read_varint(data, i)
            value = data[i:i + size]
            i += size
        elif wire == 1:
            value = data[i:i + 8]
            i += 8
        elif wire == 5:
            value = data[i:i + 4]
            i += 4
        else:
            raise ValueError("unsupported wire type %d" % wire)
        fields.append((number, wire, value))
    return fields


def serialize(fields):
    out = bytearray()
    for number, wire, value in fields:
        out += write_varint(number << 3 | wire)
        if wire == 0:
            out += write_varint(value)
        elif wire == 2:
            out += write_varint(len(value)) + value
        else:
            out += value
    return bytes(out)


CREDIT = re.compile(rb"^Converted for [^ ]+ from ")
NEW = b"Converted by Ecom Swift LLC from "

for path in sys.argv[1:]:
    data = open(path, "rb").read()
    top = parse(data)
    assert serialize(top) == data, "%s: cannot be read back exactly" % path
    changed = 0
    for t, (number, wire, value) in enumerate(top):
        if number != 2 or wire != 2:  # Model.description
            continue
        description = parse(value)
        for d, (n2, w2, v2) in enumerate(description):
            if n2 != 100 or w2 != 2:  # ModelDescription.metadata
                continue
            metadata = parse(v2)
            for m, (n3, w3, v3) in enumerate(metadata):
                if n3 == 3 and w3 == 2 and CREDIT.match(v3):  # Metadata.author
                    metadata[m] = (n3, w3, CREDIT.sub(NEW, v3, count=1))
                    changed += 1
            description[d] = (n2, w2, serialize(metadata))
        top[t] = (number, wire, serialize(description))
    if changed != 1:
        sys.exit("%s: expected one credit line to rewrite, found %d" % (path, changed))
    open(path, "wb").write(serialize(top))
    print("credit line updated in %s" % path)
