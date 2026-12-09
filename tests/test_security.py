import io
import os
import sys
import pathlib
import pytest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "scripts"))

import backup_crypto


class FakeHeaders(dict):
    def get(self, key, default=None):
        for k, v in self.items():
            if k.lower() == key.lower():
                return v
        return default


class FakeResponse:
    def __init__(self, payload: bytes, content_length=None):
        self._buf = io.BytesIO(payload)
        self.headers = FakeHeaders()
        if content_length is not None:
            self.headers["Content-Length"] = str(content_length)

    def read(self, n=-1):
        return self._buf.read(n)


def test_backup_aes_gcm_roundtrip_and_tamper():
    key = "super-secret-waga-key-2026"
    data = b"sqlite-db-binary-payload-12345"
    enc = backup_crypto.encrypt_bytes(data, key)
    assert enc.startswith(b"WAGAGCM1")
    assert backup_crypto.decrypt_bytes(enc, key) == data

    # Модификация любого байта шифротекста должна вызывать ошибку аутентификации
    tampered = bytearray(enc)
    tampered[-1] ^= 0xFF
    with pytest.raises(Exception):
        backup_crypto.decrypt_bytes(bytes(tampered), key)


def test_waga_sub_read_limited():
    sub_path = ROOT / "scripts" / "waga-sub.py"
    if not sub_path.exists():
        pytest.skip("waga-sub.py not present")
    ns = {}
    code = sub_path.read_text(encoding="utf-8")
    marker = "# === WAGA v1.5.3 SECURITY & RESOURCE HARDENING ==="
    assert marker in code
    exec(code[code.index(marker):], ns)

    ok_resp = FakeResponse(b"a" * 1024, content_length=1024)
    assert len(ns["waga_read_limited"](ok_resp, max_bytes=2048)) == 1024

    big_header_resp = FakeResponse(b"a" * 10, content_length=999999)
    with pytest.raises(ns["WagaUpstreamTooLargeError"]):
        ns["waga_read_limited"](big_header_resp, max_bytes=2048)

    big_stream_resp = FakeResponse(b"a" * 5000)
    with pytest.raises(ns["WagaUpstreamTooLargeError"]):
        ns["waga_read_limited"](big_stream_resp, max_bytes=2048)

    assert ns["waga_sanitize_hwid"]("abc-123_XYZ\r\nEvil: 1") == "abc-123_XYZEvil1"
