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
    assert enc.startswith((b"WAGAGCM1", b"WAGAGCM2"))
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
    assert len(sums_lines) == 9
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

    assert (ROOT / "VERSION").read_text(encoding="utf-8").strip() == (Path(__file__).resolve().parent.parent / "VERSION").read_text(encoding="utf-8").strip().lstrip("v")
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
            assert f"WAGA v{(ROOT / 'VERSION').read_text(encoding='utf-8').strip()}" in res.stdout

def test_v163_subscription_streaming_and_semaphore_lifetime(tmp_path):
    import importlib.util
    import io
    import threading
    import time

    spec = importlib.util.spec_from_file_location("waga_sub_v163", ROOT / "scripts" / "waga-sub.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    for size in (65536, 1024 * 1024, 4 * 1024 * 1024, 8 * 1024 * 1024):
        payload = b"A" * size
        resp = mod._WagaHardenedResponse(io.BytesIO(payload), deadline=time.monotonic() + 10.0, max_bytes=16 * 1024 * 1024)
        chunks = []
        while True:
            part = resp.read(16384)
            if not part:
                break
            chunks.append(part)
        assert sum(len(c) for c in chunks) == size

    line_resp = mod._WagaHardenedResponse(io.BytesIO(b"line1\n" + (b"x" * 20000) + b"\nlast"), deadline=time.monotonic() + 5.0)
    assert line_resp.readline() == b"line1\n"
    assert len(line_resp.readline()) == 20001
    assert line_resp.readline() == b"last"

    mod._WAGA_SUB_SEMAPHORE = threading.BoundedSemaphore(1)
    r1 = mod._waga_open_with_semaphore(lambda req, timeout=5.0: io.BytesIO(b"hello world"), "http://127.0.0.1/a", timeout=5.0)
    assert mod._WAGA_SUB_SEMAPHORE.acquire(blocking=False) is False
    assert r1.read() == b"hello world"
    r1.close()
    assert mod._WAGA_SUB_SEMAPHORE.acquire(blocking=False) is True
    mod._WAGA_SUB_SEMAPHORE.release()

    dead_file = tmp_path / "dead_nodes.list"
    dead_file.write_text("bad.example.com\n", encoding="utf-8")
    dead_set = mod._waga_load_dead_nodes(str(dead_file))
    uris = [
        "vless://11111111-1111-1111-1111-111111111111@bad.example.com:443#Dead",
        "vless://11111111-1111-1111-1111-111111111111@good.example.com:443#Alive",
    ]
    filtered = mod._waga_filter_dead_nodes(uris, dead_set)
    assert len(filtered) == 1 and "good.example.com" in filtered[0]
    assert mod._waga_filter_dead_nodes([uris[0]], dead_set) == [uris[0]]


def test_v163_streaming_backup_crypto_bounds_and_atomic_decrypt(tmp_path):
    import importlib.util
    import pytest

    spec = importlib.util.spec_from_file_location("backup_crypto_v163", ROOT / "tools" / "backup_crypto.py")
    crypto = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(crypto)

    key_file = tmp_path / "backup.key"
    key_file.write_bytes(b"super-secret-v163-key-material")
    src = tmp_path / "payload.bin"
    enc = tmp_path / "payload.bin.gcm"
    dec = tmp_path / "payload.dec.bin"

    original = os.urandom(200 * 1024 + 137)
    src.write_bytes(original)

    with pytest.raises(ValueError):
        crypto.encrypt_file(src, enc, key_file, chunk_size=0)

    crypto.encrypt_file(src, enc, key_file, chunk_size=65536)
    assert enc.read_bytes().startswith(b"WAGAGCM2")
    crypto.verify_file(enc, key_file)
    crypto.decrypt_file(enc, dec, key_file)
    assert dec.read_bytes() == original

    # Verify backward-compatible WAGAGCM1 decryption
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM as _AESGCM
    _raw_k = crypto.load_key(key_file)
    _nonce1 = b"0123456789ab"
    _blob1 = b"WAGAGCM1" + _nonce1 + _AESGCM(_raw_k).encrypt(_nonce1, b"legacy-v1-ok", b"WAGAGCM1")
    assert crypto.decrypt_bytes(_blob1, b"super-secret-v163-key-material") == b"legacy-v1-ok"

    tampered = tmp_path / "tampered.gcm"
    bad_dec = tmp_path / "should_not_exist.bin"
    raw = bytearray(enc.read_bytes())
    raw[-5] ^= 0xFF
    tampered.write_bytes(bytes(raw))
    with pytest.raises(Exception):
        crypto.decrypt_file(tampered, bad_dec, key_file)
    assert not bad_dec.exists()


def test_v163_sentinel_rce_protection_l3_and_source_only(tmp_path):
    from pathlib import Path
    import json
    import shutil
    import subprocess

    assert (ROOT / "VERSION").read_text(encoding="utf-8").strip() == (Path(__file__).resolve().parent.parent / "VERSION").read_text(encoding="utf-8").strip().lstrip("v")

    waga_txt = (ROOT / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert waga_txt.count("fetch_release()") == 1
    assert waga_txt.count("waga_download_verified_release()") == 1
    assert 'WAGA_SIG_NS="waga-release"' in waga_txt
    assert 'WAGA_SIG_ID="waga-release@3x-ui-waga"' in waga_txt
    assert "waga-vpn-release" not in waga_txt
    assert "IKtGDvOcp" not in waga_txt

    bash_exe = next(
        (c for c in (shutil.which("bash"), r"C:\Program Files\Git\bin\bash.exe", r"C:\Program Files\Git\usr\bin\bash.exe")
         if c and Path(c).exists() and "system32" not in c.lower()),
        None,
    )
    if not bash_exe:
        return

    res = subprocess.run(
        [bash_exe, "-ec", "source scripts/waga.sh --source-only; declare -F _waga_ver_newer >/dev/null; _waga_ver_newer 1.6.2 1.6.3 && _waga_render_main_menu 0"],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=True,
    )
    assert f'WAGA v{(Path(__file__).resolve().parent.parent / "VERSION").read_text(encoding="utf-8").strip().lstrip("v")}' in res.stdout

    pwn_marker = tmp_path / "pwned.txt"
    nodes_conf = tmp_path / "sub-nodes.conf"
    state_dir = tmp_path / "sentinel_state"
    nodes_conf.write_text(f"127.0.0.1; touch {pwn_marker.as_posix()}|443|evil\n", encoding="utf-8")

    env = dict(os.environ, WAGA_SUB_NODES_CONF=str(nodes_conf), WAGA_SENTINEL_STATE_DIR=str(state_dir))
    sres = subprocess.run(
        [bash_exe, "-c", "source scripts/lib/sentinel.sh; waga_sentinel_run --json"],
        cwd=str(ROOT),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    assert not pwn_marker.exists(), "RCE through sub-nodes.conf hostname must be impossible!"
    data = json.loads(sres.stdout.strip().splitlines()[-1])
    assert data["L3_external"] == 0
    assert data["ok"] is False
    assert "l3_external_nodes_degraded" in data["issues"]


def test_v164_p0_integration_and_menu():
    import shutil
    import subprocess
    import tempfile
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    bash_exe = next(
        (
            c
            for c in (
                shutil.which("bash"),
                r"C:\Program Files\Git\bin\bash.exe",
                r"C:\Program Files\Git\usr\bin\bash.exe",
            )
            if c and Path(c).exists() and "system32" not in c.lower()
        ),
        None,
    )
    assert bash_exe, "Git Bash not found"

    waga_text = (root / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert "14." in waga_text and "Telegram-бот и Sentinel" in waga_text
    assert "15." in waga_text and "Установить рекомендуемый пакет" in waga_text
    assert 'fetch_release "$latest" "$tmp"' not in waga_text
    assert "AAAAC3NzaC1lZDI1NTE5AAAAAAAAC3Nza" not in waga_text
    assert "WAGA_RELEASE_LEGACY_PUBKEY" in waga_text

    sub_text = (root / "scripts" / "waga-sub.py").read_text(encoding="utf-8")
    assert "_WagaBoundedThreadingHTTPServer" in sub_text
    assert "_waga_bounded_http_error_body" in sub_text
    assert "_waga_apply_dead_node_filter" in sub_text
    assert "max_bytes=MAX_GEO_BYTES" in sub_text
    assert "max_bytes=WAGA_MAX_AWG_BYTES" in sub_text

    with tempfile.TemporaryDirectory() as td:
        env_file = Path(td) / "waga.env"
        cmd = (
            "source scripts/waga.sh --source-only; "
            f'WAGA_ENV_FILE="{env_file.as_posix()}"; '
            '_waga_tg_save_vars "123456789:AABBCCDDEEFFggHHiiJJkkLLmmNNooPPqq" "-1001234567890"; '
            'TG_BOT_TOKEN=""; TG_CHAT_ID=""; '
            "_waga_tg_load_vars; "
            'test "$TG_BOT_TOKEN" = "123456789:AABBCCDDEEFFggHHiiJJkkLLmmNNooPPqq"; '
            'test "$TG_CHAT_ID" = "-1001234567890"'
        )
        res = subprocess.run(
            [bash_exe, "-ec", cmd],
            cwd=str(root),
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        assert res.returncode == 0, f"stderr: {res.stderr}"
        assert res.stderr.strip() == ""


def test_v165_audit_fixes_and_resilience():
    import importlib.util
    import os
    import shutil
    import subprocess
    import tempfile
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    bash_exe = next(
        (
            c
            for c in (
                shutil.which("bash"),
                r"C:\Program Files\Git\bin\bash.exe",
                r"C:\Program Files\Git\usr\bin\bash.exe",
            )
            if c and Path(c).exists() and "system32" not in c.lower()
        ),
        None,
    )
    assert bash_exe, "Git Bash not found"

    # P0.1: Shebang строго на 1-й строке
    waga_lines = (root / "scripts" / "waga.sh").read_text(encoding="utf-8").splitlines()
    assert waga_lines[0] == "#!/usr/bin/env bash"

    # P0.2: Нет устаревших путей $tmp/waga-sub.py
    waga_text = "\n".join(waga_lines)
    assert '"$tmp/waga-sub.py"' not in waga_text
    assert '"$tmp/waga.sh"' not in waga_text
    assert '"--sentinel "*|"sentinel "*)' in waga_text
    assert '"--verify "*|"verify "*)' in waga_text

    # P0.5 & 3.3: Безопасный .env без исполнения кода ($(), ``) и /etc/waga/tg.env
    with tempfile.TemporaryDirectory() as td:
        tg_file = Path(td) / "tg.env"
        marker = Path(td) / "pwned"
        tricky_token = f'123456789:AA$(touch "{marker.as_posix()}")`id`\\"\\\\'
        cmd = (
            "source scripts/waga.sh --source-only; "
            f'WAGA_TG_ENV_FILE="{tg_file.as_posix()}"; '
            f"_waga_tg_save_vars '{tricky_token}' '-1009876543210'; "
            'TG_BOT_TOKEN=""; TG_CHAT_ID=""; '
            "_waga_tg_load_vars; "
            f'test "$TG_BOT_TOKEN" = \'{tricky_token}\'; '
            'test "$TG_CHAT_ID" = "-1009876543210"'
        )
        res = subprocess.run([bash_exe, "-ec", cmd], cwd=str(root), capture_output=True, text=True, encoding="utf-8")
        assert res.returncode == 0, f"stderr: {res.stderr}"
        assert not marker.exists(), "Command injection occurred while loading .env!"

    # P1: YAML dead_nodes filter + stale-if-error disk cache в waga-sub.py
    spec = importlib.util.spec_from_file_location("waga_sub_v165", str(root / "scripts" / "waga-sub.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    with tempfile.TemporaryDirectory() as td:
        dead_list = Path(td) / "dead_nodes.list"
        dead_list.write_text("bad.example.com\n", encoding="utf-8")
        os.environ["WAGA_DEAD_NODES_FILE"] = str(dead_list)
        os.environ["WAGA_SUB_CACHE_DIR"] = str(Path(td) / "cache")

        yaml_in = (
            "mixed-port: 7890\n"
            "proxies:\n"
            "  - name: BadNode\n"
            "    type: vless\n"
            "    server: bad.example.com\n"
            "    port: 443\n"
            "  - name: GoodNode\n"
            "    type: vless\n"
            "    server: good.example.com\n"
            "    port: 443\n"
        ).encode("utf-8")
        yaml_out = mod._waga_apply_dead_node_filter(yaml_in).decode("utf-8")
        assert "bad.example.com" not in yaml_out
        assert "good.example.com" in yaml_out
        assert "7890" in yaml_out

        # Проверка stale-if-error
        mod._waga_save_stale_snapshot("sub1", "Happ/1.0", {"content-type": "text/plain"}, b"vless://good.example.com:443#OK\n")
        snap = mod._waga_load_stale_snapshot("sub1", "Happ/1.0")
        assert snap is not None and b"good.example.com" in snap[1]
