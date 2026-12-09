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

    sanitized_hwid = ns["waga_sanitize_hwid"]("abc-123_XYZ\r\nEvil: 1")
    assert sanitized_hwid == "abc-123_XYZEvil:1"
    assert "\r" not in sanitized_hwid and "\n" not in sanitized_hwid

def test_patch0012_geo_and_http_error_bounds():
    import io
    import urllib.error

    sub_path = ROOT / "scripts" / "waga-sub.py"
    ns = {}
    code = sub_path.read_text(encoding="utf-8")
    marker = "# === WAGA v1.5.3 SECURITY & RESOURCE HARDENING ==="
    exec(code[code.index(marker):], ns)

    # 1. Недоверенный хост для GeoIP/GeoSite должен блокироваться WagaSecurityError
    with pytest.raises(ns["WagaSecurityError"]):
        ns["_waga_fetch_geo_asset"]("geoip", "https://evil.example.com/geoip.dat")

    # 2. Чтение тела HTTPError должно ограничиваться MAX_HTTP_ERROR_BYTES
    huge_err = urllib.error.HTTPError(
        url="http://127.0.0.1:2053/sub/test",
        code=502,
        msg="Bad Gateway",
        hdrs={},
        fp=io.BytesIO(b"X" * 200000),
    )
    msg = ns["_read_bounded_http_error"](huge_err)
    assert len(msg) == ns["MAX_HTTP_ERROR_BYTES"]

def test_patch0014_supply_chain_and_gcm_backup():
    install_sh = ROOT / "scripts" / "waga-install.sh"
    waga_sh = ROOT / "scripts" / "waga.sh"
    release_yml = ROOT / ".github" / "workflows" / "release.yml"
    sums_file = ROOT / "SHA256SUMS"

    assert install_sh.exists(), "scripts/waga-install.sh must exist"
    install_txt = install_sh.read_text(encoding="utf-8")
    assert "--source-only" in install_txt
    assert "ssh-keygen -Y verify" in install_txt
    assert "waga-release" in install_txt

    waga_txt = waga_sh.read_text(encoding="utf-8")
    assert "aes-256-cbc" not in waga_txt, "Legacy AES-256-CBC must be completely removed"
    assert "RWQ3bWFnYS" not in waga_txt, "Dummy signify placeholder keys must be removed"
    assert "backup_crypto.py" in waga_txt
    assert ".backup '" in waga_txt

    rel_txt = release_yml.read_text(encoding="utf-8")
    assert "-n waga-release" in rel_txt
    assert "scripts/waga-install.sh" in rel_txt

    sums_txt = sums_file.read_text(encoding="utf-8")
    for req in (
        "VERSION",
        "scripts/waga.sh",
        "scripts/waga-install.sh",
        "scripts/waga-sub.py",
        "tools/backup_crypto.py",
        "tools/core-compat.sh",
        "data/domains.json",
        "data/routing.json",
    ):
        assert req in sums_txt, f"{req} missing from SHA256SUMS"

def test_patch0015_sentinel_antiloop_and_hashes(tmp_path):
    import hashlib
    from pathlib import Path
    import shutil
    import subprocess

    # 1. Verify every SHA256SUMS entry matches actual file bytes
    sums_lines = [
        line.strip()
        for line in (ROOT / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    assert len(sums_lines) == 8
    for line in sums_lines:
        expected_hash, rel_path = line.split("  ", 1)
        actual_hash = hashlib.sha256((ROOT / rel_path).read_bytes()).hexdigest()
        assert actual_hash == expected_hash, f"Hash mismatch for {rel_path}"

    # 2. Verify Sentinel 4-level engine is bundled into scripts/waga.sh
    waga_txt = (ROOT / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert "4-Level Sentinel Health Engine" in waga_txt
    assert "_waga_sentinel_check_integrity" in waga_txt
    assert "_waga_sentinel_heal_unit" in waga_txt

    # 3. Verify CI enforces SHA256SUMS & build-waga.sh sync
    ci_txt = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    assert "sha256sum -c SHA256SUMS" in ci_txt
    assert "git diff --exit-code scripts/waga.sh" in ci_txt

    # 4. Run live Bash test of _waga_sentinel_can_restart anti-loop rate limiter
    bash_exe = None
    for cand in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if cand and Path(cand).exists() and "system32" not in cand.lower():
            bash_exe = cand
            break
    if bash_exe:
        state_dir = tmp_path / "sentinel_state"
        sentinel_posix = (ROOT / "scripts" / "lib" / "sentinel.sh").as_posix()
        state_posix = state_dir.as_posix()
        script = f'''
        set -euo pipefail
        export WAGA_SENTINEL_STATE_DIR="{state_posix}"
        export WAGA_SENTINEL_MAX_RESTARTS=3
        export WAGA_SENTINEL_WINDOW_SEC=600
        source "{sentinel_posix}"
        _waga_sentinel_can_restart "x-ui"
        _waga_sentinel_can_restart "x-ui"
        _waga_sentinel_can_restart "x-ui"
        if _waga_sentinel_can_restart "x-ui"; then
          echo "UNEXPECTED_ALLOW_4TH"
          exit 1
        fi
        # Different unit bucket must remain independent
        _waga_sentinel_can_restart "nginx"
        echo "ANTILOOP_OK"
        '''
        res = subprocess.run([bash_exe, "-c", script], capture_output=True, text=True, check=True)
        assert "ANTILOOP_OK" in res.stdout

def test_v162_release_fixes():
    from pathlib import Path
    import shutil
    import subprocess

    assert (ROOT / "VERSION").read_text(encoding="utf-8").strip() == "1.6.2"
    assert not (ROOT / "ci (1).yml").exists(), "Duplicate ci (1).yml in repo root must be removed"

    install_txt = (ROOT / "scripts" / "waga-install.sh").read_text(encoding="utf-8")
    assert "releases/latest/download" in install_txt
    assert "releases/download/" in install_txt

    sentinel_txt = (ROOT / "scripts" / "lib" / "sentinel.sh").read_text(encoding="utf-8")
    assert "grep -i xray || true" in sentinel_txt

    waga_txt = (ROOT / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert "_waga_tg_backup_verify()" in waga_txt
    assert "_waga_render_main_menu()" in waga_txt

    bash_exe = None
    for cand in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if cand and Path(cand).exists() and "system32" not in cand.lower():
            bash_exe = cand
            break
    if bash_exe:
        for cols in (60, 80, 100):
            env = dict(os.environ, NO_COLOR="1", WAGA_ASCII="1", WAGA_BANNER="0", COLUMNS=str(cols))
            res = subprocess.run(
                [bash_exe, "-ec", "source scripts/waga.sh --source-only; _waga_render_main_menu 0"],
                cwd=str(ROOT),
                env=env,
                capture_output=True,
                text=True,
                encoding="utf-8",
                check=True,
            )
            assert "WAGA v1.6.2" in res.stdout

