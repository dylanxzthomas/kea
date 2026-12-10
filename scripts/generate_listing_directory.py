#!/usr/bin/env python3
"""Regenerate the bundled SEC listing index with the app's receipt validators.

Design: docs/design/data-sources.md
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

from check_owner_native import ROOT, SOURCES


def history_ranges(archive):
    """Record each top-level receipt's exact UTF-8 byte range in the original archive."""
    document = archive.decode("utf-8")
    decoder = json.JSONDecoder()
    whitespace = re.compile(r"\s*")
    cursor = whitespace.match(document).end()
    if document[cursor] != "{":
        raise ValueError("Expected an object of listing receipts")
    cursor = whitespace.match(document, cursor + 1).end()
    character_end = byte_end = 0
    ranges = {}
    while document[cursor] != "}":
        key, key_end = decoder.raw_decode(document, cursor)
        separator = whitespace.match(document, key_end).end()
        if not isinstance(key, str) or key in ranges or document[separator] != ":":
            raise ValueError("Invalid or repeated listing identity")
        start = whitespace.match(document, separator + 1).end()
        receipt, end = decoder.raw_decode(document, start)
        if not isinstance(receipt, dict):
            raise ValueError("Expected a listing receipt object")
        offset = byte_end + len(document[character_end:start].encode("utf-8"))
        length = len(document[start:end].encode("utf-8"))
        ranges[key] = {"offset": offset, "length": length}
        character_end, byte_end = end, offset + length
        cursor = whitespace.match(document, end).end()
        if document[cursor] == ",":
            cursor = whitespace.match(document, cursor + 1).end()
        elif document[cursor] != "}":
            raise ValueError("Missing receipt separator")
    if document[cursor + 1:].strip():
        raise ValueError("Unexpected content after listing receipts")
    return ranges


def ranked_ranges(archive):
    """Index separate ranked and filterable receipts for each metric and period."""
    document = archive.decode("utf-8")
    decoder = json.JSONDecoder()
    whitespace = re.compile(r"\s*")
    opening = whitespace.match(document).end()
    if document[opening] != "[":
        raise ValueError("Expected an array of ranked receipts")
    cursor = whitespace.match(document, opening + 1).end()
    character_end = byte_end = 0
    ranges = {}
    while document[cursor] != "]":
        receipt, end = decoder.raw_decode(document, cursor)
        scope = "thresholds" if receipt.get("criteria") is not None else "ranked"
        key = f"{receipt['metric']}:{receipt['period']}:{scope}"
        if key in ranges:
            raise ValueError("Repeated ranked receipt identity")
        offset = byte_end + len(document[character_end:cursor].encode("utf-8"))
        length = len(document[cursor:end].encode("utf-8"))
        ranges[key] = {"offset": offset, "length": length}
        character_end, byte_end = end, offset + length
        cursor = whitespace.match(document, end).end()
        if document[cursor] == ",":
            cursor = whitespace.match(document, cursor + 1).end()
        elif document[cursor] != "]":
            raise ValueError("Missing ranked receipt separator")
    if document[cursor + 1:].strip():
        raise ValueError("Unexpected content after ranked receipts")
    return ranges


with tempfile.TemporaryDirectory(prefix="kea-listing-directory-") as directory:
    executable = Path(directory) / "generate"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", *SOURCES,
                    "scripts/generate_listing_directory.swift", "-o", str(executable)], cwd=ROOT, check=True, timeout=240)
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=30)

assets = ROOT / "App" / "IncludedFinancials"
path = assets / "Listing-directory.json"
archive = (assets / "Listed-histories.json").read_bytes()
screens = (assets / "Stock-screens.json").read_bytes()
index = json.loads(path.read_text(encoding="utf-8"))
ranges = history_ranges(archive)
ranked = ranked_ranges(screens)
expected = {f"{item['cik']}:{item['symbol']}:{item['exchange']}" for item in index["historyListings"]}
ranked_coverage = {key for key in ranked if key.endswith(":ranked")}
if (set(ranges) != expected or set(index["rankedArchive"]["listingCoverage"]) != ranked_coverage
        or hashlib.sha256(archive).hexdigest() != index["historyHash"]
        or hashlib.sha256(screens).hexdigest() != index["screenHash"]):
    raise ValueError("Listing index and archive no longer match")
index["historyRanges"] = ranges
index["rankedArchive"]["ranges"] = ranked
with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=assets, prefix=".listing-directory-", delete=False) as output:
    generated = Path(output.name)
    json.dump(index, output, separators=(",", ":"), sort_keys=True)
    output.write("\n")
try:
    generated.replace(path)
finally:
    generated.unlink(missing_ok=True)
print(f"Indexed {len(ranges)} listing receipts and {len(ranked)} ranked screen receipts by byte range.")
