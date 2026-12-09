import http.server
import importlib.util
import io
import pathlib
import threading
import time
import urllib.error

ROOT = pathlib.Path(__file__).resolve().parents[1]
SUB_PATH = ROOT / "scripts" / "waga-sub.py"


def _load_sub_module():
    spec = importlib.util.spec_from_file_location("waga_sub_p0", str(SUB_PATH))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _expect_raises(exc_cls, fn, *args, **kwargs):
    try:
        fn(*args, **kwargs)
    except exc_cls:
        return
    raise AssertionError(f"Expected {exc_cls.__name__} to be raised")


def test_ssrf_blocks_non_loopback_and_scheme_mismatch():
    mod = _load_sub_module()
    assert mod.waga_validate_upstream_url(
        "http://127.0.0.1:2053/sub/abc", "http://127.0.0.1:2053"
    ) == "http://127.0.0.1:2053/sub/abc"

    _expect_raises(
        mod.WagaSecurityError,
        mod.waga_validate_upstream_url,
        "http://169.254.169.254/latest/meta-data/",
        "http://127.0.0.1:2053",
    )
    _expect_raises(
        mod.WagaSecurityError,
        mod.waga_validate_upstream_url,
        "http://127.0.0.1:8080/admin",
        "http://127.0.0.1:2053",
    )
    _expect_raises(
        mod.WagaSecurityError,
        mod.waga_validate_upstream_url,
        "file:///etc/passwd",
        "http://127.0.0.1:2053",
    )


def test_ssrf_redirect_handler_blocks_redirects():
    mod = _load_sub_module()
    handler = mod._WagaNoRedirectHandler()
    req = mod._waga_urlrequest.Request("http://127.0.0.1:2053/sub/token")
    _expect_raises(
        urllib.error.HTTPError,
        handler.redirect_request,
        req,
        io.BytesIO(b""),
        302,
        "Found",
        {},
        "http://169.254.169.254/",
    )


def test_header_allowlist_and_sanitization():
    mod = _load_sub_module()
    clean = mod.waga_sanitize_client_headers({
        "X-HWID": "abc-123_XYZ",
        "X-Device-OS": "Android 15",
        "X-Ver-OS": "15.0.1",
        "X-Evil-Header": "injected",
        "Host": "attacker.example.com",
    })
    assert clean == {
        "x-hwid": "abc-123_XYZ",
        "x-device-os": "Android 15",
        "x-ver-os": "15.0.1",
    }

    _expect_raises(
        mod.WagaSecurityError,
        mod.waga_sanitize_client_headers,
        {"X-HWID": "bad\r\nInjected: 1"},
    )
    _expect_raises(
        mod.WagaSecurityError,
        mod.waga_sanitize_client_headers,
        {"X-HWID": "a" * 129},
    )


def test_user_agent_normalization_and_cache_headers():
    mod = _load_sub_module()
    assert mod.waga_normalize_user_agent("HiddifyNext/2.5.7 (Android)") == "hiddify"
    assert mod.waga_normalize_user_agent("clash-verge/v1.7.7 mihomo") == "mihomo"
    assert mod.waga_normalize_user_agent("Happ/1.4.0 iOS") == "happ"
    assert mod.waga_normalize_user_agent("Mozilla/5.0 Chrome/130") == "other"

    hdrs = mod.waga_build_sub_response_headers({"Cache-Control": "public, max-age=3600", "Content-Type": "text/plain"})
    assert hdrs["Cache-Control"] == "private, no-store, no-cache, must-revalidate, max-age=0"
    assert hdrs["Vary"] == "User-Agent"
    assert hdrs["Content-Type"] == "text/plain"


def test_monotonic_deadline_enforced_on_slow_stream():
    mod = _load_sub_module()
    expired_deadline = time.monotonic() - 0.1
    _expect_raises(TimeoutError, mod.waga_read_stream_bounded, io.BytesIO(b"hello"), expired_deadline)


def test_hardened_urlopen_end_to_end():
    mod = _load_sub_module()

    class MockUpstream(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/redirect":
                self.send_response(302)
                self.send_header("Location", "http://169.254.169.254/latest/meta-data/")
                self.end_headers()
                return
            assert "X-Evil-Header" not in self.headers
            assert self.headers.get("User-Agent") == "waga-sub/hiddify"
            assert self.headers.get("x-hwid") == "dev-01"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Cache-Control", "public, max-age=9999")
            self.end_headers()
            self.wfile.write(b"vless://verified-payload")

        def log_message(self, *args):
            pass

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockUpstream)
    port = srv.server_address[1]
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    try:
        base = f"http://127.0.0.1:{port}"
        req = mod._waga_urlrequest.Request(
            f"{base}/sub/user1",
            headers={
                "User-Agent": "HiddifyNext/2.5.7",
                "X-HWID": "dev-01",
                "X-Evil-Header": "drop-me",
            },
        )
        with mod._waga_hardened_urlopen(req, timeout=5.0, configured_base=base) as resp:
            assert resp.read() == b"vless://verified-payload"
            assert resp.headers["Cache-Control"] == "private, no-store, no-cache, must-revalidate, max-age=0"

        # Проверка блокировки 302 редиректа
        redir_req = mod._waga_urlrequest.Request(f"{base}/redirect")
        _expect_raises(
            urllib.error.HTTPError,
            mod._waga_hardened_urlopen,
            redir_req,
            timeout=5.0,
            configured_base=base,
        )

        # Проверка блокировки чужого порта / SSRF
        _expect_raises(
            mod.WagaSecurityError,
            mod._waga_hardened_urlopen,
            "http://127.0.0.1:22/",
            timeout=5.0,
            configured_base=base,
        )
    finally:
        srv.shutdown()
        srv.server_close()


if __name__ == "__main__":
    test_ssrf_blocks_non_loopback_and_scheme_mismatch()
    test_ssrf_redirect_handler_blocks_redirects()
    test_header_allowlist_and_sanitization()
    test_user_agent_normalization_and_cache_headers()
    test_monotonic_deadline_enforced_on_slow_stream()
    test_hardened_urlopen_end_to_end()
    print("ALL 6 P0 HARDENING TESTS PASSED!")
