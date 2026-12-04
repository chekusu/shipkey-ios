#!/usr/bin/env python3
"""Fails when a tracked file holds something that belongs to a deployment, not to the app:
a host name outside the allowlist, an account-shaped identifier, a key, a token, an address.
See CONTRIBUTING.md. Run from anywhere inside the repository.

Every match is judged by itself: an example value on a line does not excuse another value on it.
A tracked file that cannot be read fails the check.
"""
import os
import re
import subprocess
import sys

# Hosts that may appear: example domains, the project's public pages, and public documentation.
ALLOWED_HOSTS = re.compile(
    r"(^|\.)(example\.(com|org|net)|shipkey\.dev|github\.com|githubusercontent\.com|apple\.com|w3\.org"
    r"|1password\.com|1password\.dev|bitwarden\.com|cloudflare\.com|swift\.org|localhost)$"
)
HOST = re.compile(r"(?:https?://|wss?://|webcredentials:|applinks:)([A-Za-z0-9.-]+\.[A-Za-z]{2,})")
EXAMPLE_MAIL = re.compile(r"@example\.(com|org|net)$", re.I)

# (what, pattern whose first group is the value, which values are let through)
RULES = [
    ("a 32-character hex identifier", re.compile(r"(?<![0-9a-fA-F])([0-9a-f]{32})(?![0-9a-fA-F])"), lambda v: False),
    ("a UUID (use 00000000-0000-0000-0000-000000000000 in examples)",
     re.compile(r"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})", re.I),
     lambda v: v == "00000000-0000-0000-0000-000000000000"),
    ("a private key", re.compile(r"(BEGIN [A-Z ]*PRIVATE KEY)"), lambda v: False),
    ("something shaped like a token",
     re.compile(r"((?:ops_|cek_)[A-Za-z0-9_-]{20,}|sk1\.[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,})"),
     lambda v: False),
    ("an email address", re.compile(r"([A-Za-z0-9._%+-]+@(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,})"),
     lambda v: bool(EXAMPLE_MAIL.search(v))),
    ("an IPv4 address",
     re.compile(r"(?<![0-9.])((?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9]))(?![0-9.])"),
     lambda v: False),
    ("an Apple team id (the example is ABCDE12345)", re.compile(r"DEVELOPMENT_TEAM *= *\"?([A-Z0-9]{10})\b"),
     lambda v: v == "ABCDE12345"),
]


def main() -> int:
    root = subprocess.run(["git", "rev-parse", "--show-toplevel"], check=True, capture_output=True, text=True).stdout.strip()
    listed = subprocess.run(["git", "ls-files", "-z"], check=True, capture_output=True, cwd=root).stdout
    paths = [p.decode("utf-8", "surrogateescape") for p in listed.split(b"\0") if p]
    this = os.path.relpath(os.path.abspath(__file__), root)
    problems = []
    for path in paths:
        if path == this:
            continue
        full = os.path.join(root, path)
        if os.path.islink(full):
            data = os.readlink(full).encode("utf-8", "surrogateescape")
        else:
            try:
                with open(full, "rb") as handle:
                    data = handle.read()
            except OSError as err:
                problems.append(f"{path}: cannot be read ({err.strerror})")
                continue
        if b"\0" in data:
            continue  # binary
        for number, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
            for match in HOST.finditer(line):
                host = match.group(1).lower().rstrip(".")
                if not ALLOWED_HOSTS.search(host):
                    problems.append(f'{path}:{number}: host "{host}" is not on the allowlist')
            for what, pattern, allowed in RULES:
                for match in pattern.finditer(line):
                    if not allowed(match.group(1)):
                        problems.append(f"{path}:{number}: {what}")
    for problem in problems:
        print(f"hygiene: {problem}")
    if problems:
        return 1
    print("hygiene: clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
