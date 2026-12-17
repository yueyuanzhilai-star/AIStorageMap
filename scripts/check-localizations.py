"""Validate the catalog used by the source and, optionally, a built app."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess


def source_keys(sources):
    calls = re.compile(r"\bL10n\.text\(")
    literals = re.compile(r'\bL10n\.text\(\s*("(?:[^"\\]|\\.)*")')
    keys = set()
    for path in sources.rglob("*.swift"):
        source = path.read_text(encoding="utf-8")
        matches = literals.findall(source)
        if len(matches) != len(calls.findall(source)):
            raise SystemExit(f"Localization keys must be string literals: {path}")
        keys.update(json.loads(match) for match in matches)
    return keys


def placeholders(text):
    pattern = re.compile(r"%%|%(?:(\d+)\$)?(lld|@|(?:\.\d+)?f)")
    signature = []
    for match in pattern.finditer(text):
        if match.group() != "%%":
            position, kind = match.groups()
            signature.append((int(position) if position else len(signature) + 1, kind))
    # A formatting dictionary must not mix supported arguments with stray percent tokens.
    if signature and "%" in pattern.sub("", text):
        raise SystemExit(f"Unexpected format token: {text!r}")
    return Counter(signature)


def read_catalog(resources):
    tables = {}
    for path in sorted(resources.glob("*.lproj/Localizable.strings")):
        result = subprocess.check_output(
            ["plutil", "-convert", "json", "-o", "-", str(path)], text=True
        )
        tables[path.parent.stem] = json.loads(result)
    return tables


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, nargs="?", help="optional built .app to check")
    args = parser.parse_args()
    project = Path(__file__).resolve().parent.parent
    keys = source_keys(project / "Sources")
    tables = read_catalog(project / "Resources")
    if not keys or set(tables.get("en", {}).items()) != {(key, key) for key in keys}:
        raise SystemExit("The English table must match the source keys and fallback text.")
    for language, table in tables.items():
        missing, extra = keys - table.keys(), table.keys() - keys
        if missing or extra:
            raise SystemExit(f"{language}: missing {sorted(missing)}, extra {sorted(extra)}")
        for key, value in table.items():
            if not value.strip() or placeholders(key) != placeholders(value):
                raise SystemExit(f"{language}: empty translation or format mismatch for {key!r}")
    if args.app and read_catalog(args.app / "Contents" / "Resources") != tables:
        raise SystemExit("The built app's string tables do not match the source catalog.")
    print(f"Verified {len(keys)} strings across {len(tables)} languages.")


if __name__ == "__main__":
    main()
