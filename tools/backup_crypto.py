#!/usr/bin/env python3
"""Аутентифицированное шифрование бэкапов WAGA (AES-256-GCM + PBKDF2-HMAC-SHA256)."""
import argparse
import os
import struct
import sys

MAGIC = b"WAGAGCM1"
SALT_LEN = 16
NONCE_LEN = 12
ITERATIONS = 200_000


def _derive_key(passphrase: bytes, salt: bytes) -> bytes:
    import hashlib
    return hashlib.pbkdf2_hmac("sha256", passphrase, salt, ITERATIONS, dklen=32)


def encrypt_bytes(plaintext: bytes, passphrase: str) -> bytes:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    salt = os.urandom(SALT_LEN)
    nonce = os.urandom(NONCE_LEN)
    key = _derive_key(passphrase.encode("utf-8"), salt)
    ct = AESGCM(key).encrypt(nonce, plaintext, MAGIC)
    return MAGIC + salt + nonce + ct


def decrypt_bytes(blob: bytes, passphrase: str) -> bytes:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    header_len = len(MAGIC) + SALT_LEN + NONCE_LEN
    if len(blob) < header_len + 16 or not blob.startswith(MAGIC):
        raise ValueError("Неверный заголовок или повреждённый архив WAGAGCM1")
    salt = blob[len(MAGIC):len(MAGIC) + SALT_LEN]
    nonce = blob[len(MAGIC) + SALT_LEN:header_len]
    ct = blob[header_len:]
    key = _derive_key(passphrase.encode("utf-8"), salt)
    return AESGCM(key).decrypt(nonce, ct, MAGIC)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=["encrypt", "decrypt", "verify"])
    p.add_argument("-i", "--input", required=True)
    p.add_argument("-o", "--output", default="")
    p.add_argument("-k", "--key-file", required=True)
    args = p.parse_args()

    with open(args.key_file, "rb") as kf:
        passphrase = kf.read().decode("utf-8").strip()
    if not passphrase:
        print("ERROR: Пустой файл ключа", file=sys.stderr)
        return 1

    with open(args.input, "rb") as inf:
        data = inf.read()

    if args.mode == "encrypt":
        out = encrypt_bytes(data, passphrase)
        with open(args.output, "wb") as outf:
            outf.write(out)
    else:
        plain = decrypt_bytes(data, passphrase)
        if args.mode == "decrypt" and args.output:
            with open(args.output, "wb") as outf:
                outf.write(plain)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
