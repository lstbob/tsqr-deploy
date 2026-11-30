#!/usr/bin/env python3
"""Print an Autheo password hash (PBKDF2, HMAC-SHA256, 100,000 iterations)."""
import base64
import getpass
import hashlib
import os
import sys

ITERATIONS = 100_000


def hash_password(password: str, salt: bytes | None = None) -> str:
    if salt is None:
        salt = os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ITERATIONS, 32)
    return f"{ITERATIONS}.{base64.b64encode(salt).decode()}.{base64.b64encode(digest).decode()}"


def main() -> None:
    password = sys.argv[1] if len(sys.argv) > 1 else getpass.getpass("Password: ")
    print(hash_password(password))


if __name__ == "__main__":
    main()
