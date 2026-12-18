"""Emit the exhaustive build, test and automation input manifest from the repo root."""

import hashlib
import os
from pathlib import Path
import subprocess
import sys


def source_paths():
    # Include tracked inputs and local additions before they reach the index.
    # Never use a Swift-only filter: asset catalogs, schemes and CI matter too.
    listing = subprocess.check_output(["git", "ls-files", "-co", "--exclude-standard", "-z"])
    documents = {b"AGENTS.md", b"ENGINEERING_GOVERNANCE.md", b"GATE_CARD.md",
                 b"README.md", b".github/PULL_REQUEST_TEMPLATE.md"}
    files = sorted(path for path in listing.split(b"\0") if path and path not in documents
                   and not path.startswith(b"docs/"))
    if not files or len(files) != len(set(files)):
        raise SystemExit("Expected a nonempty, unambiguous repository inventory")
    return files


def main():
    for name in source_paths():
        path = Path(os.fsdecode(name))
        # Refuse aliases and names requiring escaped checksum-file syntax.
        if (any(c < 32 or c == 127 for c in name) or b"\\" in name
                or path.is_absolute() or ".." in path.parts or path.is_symlink()
                or any(parent.is_symlink() for parent in path.parents) or not path.is_file()):
            raise SystemExit(f"Missing or unsupported candidate input: {name!r}")
        digest = hashlib.sha256()
        with path.open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        sys.stdout.buffer.write(digest.hexdigest().encode("ascii") + b"  " + name + b"\n")


if __name__ == "__main__":
    main()
