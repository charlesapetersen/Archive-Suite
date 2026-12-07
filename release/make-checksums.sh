#!/bin/bash
# Write or verify a portable SHA-256 manifest for a flat release directory.
set -euo pipefail

exec python3 - "$@" <<'PY'
import hashlib
import os
from pathlib import Path
import re
import sys
import tempfile

MANIFEST = "SHA256SUMS.txt"
USAGE = """Usage:
  release/make-checksums.sh generate DIRECTORY ARTIFACT [ARTIFACT ...]
  release/make-checksums.sh verify DIRECTORY [ARTIFACT ...]
Pass artifact basenames (quote names with spaces). Verify with an artifact list
to also check that the manifest covers exactly the intended release files."""


def inventory(names):
    if not names:
        raise ValueError("at least one artifact is required")
    for name in names:
        if (not name or name in {".", "..", MANIFEST}
                or "/" in name or "\\" in name
                or any(ord(char) < 32 or ord(char) == 127 for char in name)):
            raise ValueError(f"invalid artifact basename: {name!r}")
    if len(names) != len(set(names)):
        raise ValueError("duplicate artifact names")
    return sorted(names)


def regular_file(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"expected a regular file: {path}")
    return path


def digest(path):
    sha256 = hashlib.sha256()
    with regular_file(path).open("rb") as artifact:
        for block in iter(lambda: artifact.read(1024 * 1024), b""):
            sha256.update(block)
    return sha256.hexdigest()


def generate(directory, names):
    lines = [f"{digest(directory / name)}  {name}\n" for name in inventory(names)]
    manifest = directory / MANIFEST
    if manifest.is_symlink() or (manifest.exists() and not manifest.is_file()):
        raise ValueError(f"expected a regular manifest file: {manifest}")
    # Replace the old manifest only after every artifact has been hashed.
    fd, temp = tempfile.mkstemp(prefix=f".{MANIFEST}.", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as output:
            output.writelines(lines)
        os.replace(temp, manifest)
    finally:
        Path(temp).unlink(missing_ok=True)
    print(manifest)


def verify(directory, expected_names):
    manifest = regular_file(directory / MANIFEST)
    with manifest.open(encoding="utf-8", newline="") as source:
        entries = {}
        for number, line in enumerate(source, 1):
            match = re.fullmatch(r"([0-9a-f]{64})  (.+)\n", line)
            if not match:
                raise ValueError(f"malformed {MANIFEST} line {number}")
            checksum, name = match.groups()
            if name in entries:
                raise ValueError(f"duplicate manifest entry: {name!r}")
            entries[name] = checksum
    names = inventory(list(entries))
    if expected_names and inventory(expected_names) != names:
        raise ValueError("manifest and expected artifact list differ")
    for name in names:
        if digest(directory / name) != entries[name]:
            raise ValueError(f"checksum mismatch: {name}")
        print(f"{name}: OK")


def main(args):
    if args in (["-h"], ["--help"]):
        print(USAGE)
        return 0
    if len(args) < 2 or args[0] not in {"generate", "verify"}:
        print(USAGE, file=sys.stderr)
        return 2
    mode, path, *names = args
    try:
        directory = Path(path)
        if not directory.is_dir():
            raise ValueError(f"expected an artifact directory: {directory}")
        if mode == "generate":
            generate(directory, names)
        else:
            verify(directory, names)
    except (OSError, ValueError) as error:
        print(f"Checksums: {error}", file=sys.stderr)
        return 1
    return 0


sys.exit(main(sys.argv[1:]))
PY
