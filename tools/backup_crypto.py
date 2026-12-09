#!/usr/bin/env python3
import argparse
import hashlib
import io
import os
import secrets
import struct
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC_V1 = b"WAGAGCM1"
MAGIC_V2 = b"WAGAGCM2"
MIN_CHUNK_SIZE = 4096
MAX_CHUNK_SIZE = 4 * 1024 * 1024
DEFAULT_CHUNK_SIZE = 65536
MAX_LEGACY_V1_BYTES = 64 * 1024 * 1024


def _derive_key(raw_key: bytes | str) -> bytes:
    if isinstance(raw_key, str):
        raw_key = raw_key.encode("utf-8")
    cleaned = raw_key.strip()
    if not cleaned:
        raise ValueError("Empty backup key")
    return hashlib.sha256(cleaned).digest()


def load_key(key_path: Path) -> bytes:
    return _derive_key(key_path.read_bytes())


def _validate_chunk_size(chunk_size: int) -> int:
    if not isinstance(chunk_size, int) or isinstance(chunk_size, bool):
        raise ValueError("chunk_size must be an integer")
    if chunk_size < MIN_CHUNK_SIZE or chunk_size > MAX_CHUNK_SIZE:
        raise ValueError(
            f"chunk_size {chunk_size} out of allowed bounds [{MIN_CHUNK_SIZE}, {MAX_CHUNK_SIZE}]"
        )
    return chunk_size


def _open_private_file(path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW
    fd = os.open(str(path), flags, 0o600)
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return os.fdopen(fd, "wb")


def encrypt_stream(fin, fout, key: bytes, chunk_size: int = DEFAULT_CHUNK_SIZE) -> None:
    csize = _validate_chunk_size(chunk_size)
    aes = AESGCM(key)
    base_nonce = os.urandom(12)
    base_int = int.from_bytes(base_nonce, "big")
    header = MAGIC_V2 + struct.pack(">I", csize) + base_nonce
    fout.write(header)

    idx = 0
    while True:
        chunk = fin.read(csize)
        is_final = 1 if len(chunk) < csize else 0
        nonce = (base_int ^ idx).to_bytes(12, "big")
        aad = header + struct.pack(">QB", idx, is_final)
        ct = aes.encrypt(nonce, chunk, aad)
        fout.write(struct.pack(">IB", len(ct), is_final))
        fout.write(ct)
        idx += 1
        if is_final == 1:
            break


def _decrypt_stream(fin, fout, key: bytes) -> None:
    aes = AESGCM(key)
    magic = fin.read(8)
    if magic == MAGIC_V1:
        nonce = fin.read(12)
        if len(nonce) != 12:
            raise ValueError("Truncated WAGAGCM1 header")
        ct = fin.read(MAX_LEGACY_V1_BYTES + 1)
        if len(ct) > MAX_LEGACY_V1_BYTES:
            raise ValueError(f"Legacy WAGAGCM1 payload exceeds {MAX_LEGACY_V1_BYTES} bytes")
        pt = aes.decrypt(nonce, ct, MAGIC_V1)
        if fout is not None:
            fout.write(pt)
        return

    if magic != MAGIC_V2:
        raise ValueError(f"Invalid backup magic header: {magic!r}")

    hdr_rest = fin.read(16)
    if len(hdr_rest) != 16:
        raise ValueError("Truncated WAGAGCM2 header")
    chunk_size, = struct.unpack(">I", hdr_rest[:4])
    _validate_chunk_size(chunk_size)
    base_nonce = hdr_rest[4:16]
    header = magic + hdr_rest
    base_int = int.from_bytes(base_nonce, "big")

    idx = 0
    saw_final = False
    while True:
        rec_hdr = fin.read(5)
        if not rec_hdr:
            break
        if len(rec_hdr) != 5:
            raise ValueError("Truncated WAGAGCM2 chunk header")
        ct_len, is_final = struct.unpack(">IB", rec_hdr)
        if is_final not in (0, 1):
            raise ValueError(f"Invalid WAGAGCM2 is_final flag: {is_final}")
        if ct_len < 16 or ct_len > chunk_size + 16:
            raise ValueError(f"Invalid WAGAGCM2 chunk length: {ct_len}")
        ct = fin.read(ct_len)
        if len(ct) != ct_len:
            raise ValueError("Truncated WAGAGCM2 chunk payload")
        nonce = (base_int ^ idx).to_bytes(12, "big")
        aad = header + struct.pack(">QB", idx, is_final)
        pt = aes.decrypt(nonce, ct, aad)
        if fout is not None:
            fout.write(pt)
        idx += 1
        if is_final == 1:
            saw_final = True
            if fin.read(1):
                raise ValueError("Trailing bytes after final WAGAGCM2 chunk")
            break
    if not saw_final or idx == 0:
        raise ValueError("Missing final WAGAGCM2 chunk")


def encrypt_bytes(plaintext: bytes, key: bytes | str, chunk_size: int = DEFAULT_CHUNK_SIZE) -> bytes:
    derived = _derive_key(key)
    out = io.BytesIO()
    encrypt_stream(io.BytesIO(plaintext), out, derived, chunk_size=chunk_size)
    return out.getvalue()


def decrypt_bytes(blob: bytes, key: bytes | str) -> bytes:
    derived = _derive_key(key)
    out = io.BytesIO()
    _decrypt_stream(io.BytesIO(blob), out, derived)
    return out.getvalue()


def encrypt_file(in_path: Path, out_path: Path, key_path: Path, chunk_size: int = DEFAULT_CHUNK_SIZE) -> None:
    key = load_key(key_path)
    tmp_out = out_path.parent / f".{out_path.name}.tmp.{os.getpid()}.{secrets.token_hex(6)}"
    try:
        with in_path.open("rb") as fin, _open_private_file(tmp_out) as fout:
            encrypt_stream(fin, fout, key, chunk_size=chunk_size)
            fout.flush()
            os.fsync(fout.fileno())
        os.replace(tmp_out, out_path)
        os.chmod(out_path, 0o600)
    except Exception:
        try:
            tmp_out.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def decrypt_file(in_path: Path, out_path: Path, key_path: Path) -> None:
    key = load_key(key_path)
    tmp_out = out_path.parent / f".{out_path.name}.tmp.{os.getpid()}.{secrets.token_hex(6)}"
    try:
        with in_path.open("rb") as fin, _open_private_file(tmp_out) as fout:
            _decrypt_stream(fin, fout, key)
            fout.flush()
            os.fsync(fout.fileno())
        os.replace(tmp_out, out_path)
        os.chmod(out_path, 0o600)
    except Exception:
        try:
            tmp_out.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def verify_file(in_path: Path, key_path: Path) -> None:
    key = load_key(key_path)
    with in_path.open("rb") as fin:
        _decrypt_stream(fin, None, key)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="WAGA hardened streaming AES-256-GCM backup utility")
    parser.add_argument("action", choices=["encrypt", "decrypt", "verify"])
    parser.add_argument("-i", "--input", required=True, type=Path)
    parser.add_argument("-o", "--output", type=Path)
    parser.add_argument("-k", "--key", required=True, type=Path)
    parser.add_argument("--chunk-size", type=int, default=DEFAULT_CHUNK_SIZE)
    args = parser.parse_args(argv)

    if args.action == "encrypt":
        if not args.output:
            raise SystemExit("--output is required for encrypt")
        encrypt_file(args.input, args.output, args.key, chunk_size=args.chunk_size)
    elif args.action == "decrypt":
        if not args.output:
            raise SystemExit("--output is required for decrypt")
        decrypt_file(args.input, args.output, args.key)
    elif args.action == "verify":
        verify_file(args.input, args.key)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
