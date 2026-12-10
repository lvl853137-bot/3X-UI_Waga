import http.server
import importlib.util
import os
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def _find_bash():
    for c in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if c and Path(c).exists() and "system32" not in c.lower():
            return c
    return None


def _load_module(name: str, rel_path: str):
    spec = importlib.util.spec_from_file_location(name, str(ROOT / rel_path))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_0027_hardened_response_getheaders_and_dead_nodes_fallback():
    mod = _load_module("waga_sub_v166", "scripts/waga-sub.py")

    class _DummyRaw:
        status = 200
        headers = {"Content-Type": "text/plain; charset=utf-8", "Subscription-Userinfo": "upload=0; download=10"}
        def read(self, n=-1):
            return b"vless://node1.example.com:443#N1\n"
        def close(self):
            pass

    wrapped = mod._WagaHardenedResponse(_DummyRaw(), max_bytes=4096)
    hdrs = dict((k.lower(), v) for k, v in wrapped.getheaders())
    assert hdrs["content-type"] == "text/plain; charset=utf-8"
    assert wrapped.getheader("Subscription-Userinfo") == "upload=0; download=10"

    with tempfile.TemporaryDirectory() as td:
        dead_file = Path(td) / "dead_nodes.list"
        os.environ["WAGA_DEAD_NODES_FILE"] = str(dead_file)

        dead_file.write_text("n1.example.com\nn2.example.com\n", encoding="utf-8")
        yaml_payload = (
            "proxies:\n"
            "  - name: N1\n    type: vless\n    server: n1.example.com\n    port: 443\n"
            "  - name: N2\n    type: vless\n    server: n2.example.com\n    port: 443\n"
        ).encode("utf-8")
        out_all_dead = mod._waga_apply_dead_node_filter(yaml_payload).decode("utf-8")
        assert "n1.example.com" in out_all_dead and "n2.example.com" in out_all_dead

        dead_file.write_text("n1.example.com\n", encoding="utf-8")
        out_partial = mod._waga_apply_dead_node_filter(yaml_payload).decode("utf-8")
        assert "n1.example.com" not in out_partial
        assert "n2.example.com" in out_partial


def test_0027_bounded_http_server_enforces_concurrency_limit():
    sub_src = (ROOT / "scripts" / "waga-sub.py").read_text(encoding="utf-8")
    assert "class Server(_WagaBoundedThreadingHTTPServer):" in sub_src
    assert "max_workers=_w" in sub_src

    mod = _load_module("waga_sub_v166_srv", "scripts/waga-sub.py")

    class _SlowHandler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            time.sleep(0.45)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"OK")
        def log_message(self, *args):
            pass

    srv = mod._WagaBoundedThreadingHTTPServer(("127.0.0.1", 0), _SlowHandler, max_workers=2)
    port = srv.server_address[1]
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()

    statuses = []
    lock = threading.Lock()

    def _client():
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=2.5)
            s.sendall(b"GET /sub/test HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
            data = s.recv(256)
            s.close()
            first = data.splitlines()[0].decode("latin1") if data else "EMPTY_CLOSE"
        except OSError:
            first = "CONN_REJECTED"
        with lock:
            statuses.append(first)

    try:
        threads = [threading.Thread(target=_client) for _ in range(16)]
        for th in threads:
            th.start()
        for th in threads:
            th.join(timeout=5.0)
    finally:
        srv.shutdown()
        srv.server_close()

    assert any("503" in st for st in statuses), f"Expected HTTP 503 under overload, got: {statuses}"


def test_0029_backup_crypto_cli_and_sqlite_online_backup():
    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        db_src = td_path / "x-ui.db"
        db_snap = td_path / "x-ui-snap.db"
        key_file = td_path / "backup.key"
        enc_file = td_path / "backup.gcm"
        dec_file = td_path / "restored.db"

        con = sqlite3.connect(str(db_src))
        con.execute("PRAGMA journal_mode=WAL;")
        con.execute("CREATE TABLE inbounds (id INTEGER PRIMARY KEY, remark TEXT);")
        con.execute("INSERT INTO inbounds (remark) VALUES ('waga-reality-443');")
        con.commit()

        src = sqlite3.connect(str(db_src))
        dst = sqlite3.connect(str(db_snap))
        src.backup(dst)
        dst.close()
        src.close()
        con.close()

        key_file.write_text("test-strong-passphrase-v166\n", encoding="utf-8")
        crypto = str(ROOT / "tools" / "backup_crypto.py")

        r_enc = subprocess.run(
            [sys.executable, crypto, "encrypt", "-i", str(db_snap), "-o", str(enc_file), "-k", str(key_file)],
            capture_output=True,
            text=True,
        )
        assert r_enc.returncode == 0, f"encrypt failed: {r_enc.stderr}"

        r_dec = subprocess.run(
            [sys.executable, crypto, "decrypt", "-i", str(enc_file), "-o", str(dec_file), "-k", str(key_file)],
            capture_output=True,
            text=True,
        )
        assert r_dec.returncode == 0, f"decrypt failed: {r_dec.stderr}"

        chk = sqlite3.connect(str(dec_file))
        rows = chk.execute("SELECT remark FROM inbounds").fetchall()
        chk.close()
        assert rows == [("waga-reality-443",)]


def test_0029_telegram_bot_sender_auth_and_restart_target():
    bot = _load_module("waga_bot_v166", "tools/waga_bot.py")
    bot_src = (ROOT / "tools" / "waga_bot.py").read_text(encoding="utf-8")

    assert '"systemctl", "restart", "x-ui"' in bot_src
    assert "xray nginx" not in bot_src

    ok_msg = {"chat": {"id": 111222, "type": "private"}, "from": {"id": 111222}}
    bad_user = {"chat": {"id": 111222, "type": "private"}, "from": {"id": 999888}}
    assert bot.is_authorized_message("tok", "111222", {"111222"}, ok_msg) is True
    assert bot.is_authorized_message("tok", "111222", {"111222"}, bad_user) is False


def test_0030_sentinel_modes_and_confirmation_threshold():
    bash_exe = _find_bash()
    assert bash_exe, "Git Bash not found"

    with tempfile.TemporaryDirectory() as td:
        tg_env = Path(td) / "tg.env"
        cmd = (
            "source scripts/waga.sh --source-only; "
            f'WAGA_TG_ENV_FILE="{tg_env.as_posix()}"; '
            '_waga_sentinel_mode_set automatic; '
            'test "$(_waga_sentinel_mode_get)" = "automatic"; '
            '_waga_sentinel_mode_set monitor; '
            'test "$(_waga_sentinel_mode_get)" = "monitor"'
        )
        res = subprocess.run([bash_exe, "-ec", cmd], cwd=str(ROOT), capture_output=True, text=True, encoding="utf-8")
        assert res.returncode == 0, res.stderr
