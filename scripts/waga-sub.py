
# === WAGA v1.5.3 SECURITY & RESOURCE HARDENING ===
import os as _waga_os
import threading as _waga_thr
import urllib.error as _waga_uerr

WAGA_MAX_SUB_BYTES = int(_waga_os.environ.get("WAGA_MAX_SUB_BYTES", str(4 * 1024 * 1024)))
WAGA_MAX_AWG_BYTES = int(_waga_os.environ.get("WAGA_MAX_AWG_BYTES", str(8 * 1024 * 1024)))
WAGA_MAX_CONCURRENT = int(_waga_os.environ.get("WAGA_MAX_CONCURRENT", "16"))
_WAGA_REQ_SEM = _waga_thr.BoundedSemaphore(WAGA_MAX_CONCURRENT)


# --- WAGA v1.5.7 P0 Hardening Helpers ---
import ipaddress
import tempfile as _waga_tempfile
import time as _waga_time
import urllib.error as _waga_urlerror
import urllib.parse as _waga_urlparse
import urllib.request as _waga_urlrequest

class WagaSecurityError(ValueError):
    pass

import os
import re
import time
import urllib.parse
import urllib.request

ALLOWED_GEO_HOSTS = frozenset({
    "github.com",
    "raw.githubusercontent.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "cdn.jsdelivr.net",
})
MAX_GEO_BYTES = 48 * 1024 * 1024

_WAGA_GEO_LOCKS_GUARD = _waga_thr.Lock()
_WAGA_GEO_LOCKS: dict[str, _waga_thr.Lock] = {}

def _waga_get_geo_lock(cache_path: str) -> _waga_thr.Lock:
    key = _waga_os.path.abspath(cache_path)
    with _WAGA_GEO_LOCKS_GUARD:
        lk = _WAGA_GEO_LOCKS.get(key)
        if lk is None:
            lk = _waga_thr.Lock()
            _WAGA_GEO_LOCKS[key] = lk
        return lk

MAX_HTTP_ERROR_BYTES = 65536
HWID_SAFE_RE = re.compile(r"^[A-Za-z0-9._:-]{1,128}$")


def _read_bounded_http_error(err, limit: int = MAX_HTTP_ERROR_BYTES) -> str:
    try:
        raw = err.read(limit) or b""
        return raw.decode("utf-8", errors="replace")
    except Exception:
        return ""
    finally:
        try:
            err.close()
        except Exception:
            pass


def _read_bounded_local_file(path: str, max_bytes: int) -> str:
    size = os.path.getsize(path)
    if size > max_bytes:
        raise WagaSecurityError(f"File {path} ({size}B) exceeds limit {max_bytes}B")
    with open(path, "rb") as f:
        data = f.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise WagaSecurityError(f"File {path} exceeded limit {max_bytes}B")
    return data.decode("utf-8", errors="replace")


class _GeoTrustedRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        parsed = urllib.parse.urlsplit(newurl)
        if parsed.scheme != "https" or (parsed.hostname or "").lower() not in ALLOWED_GEO_HOSTS:
            raise WagaSecurityError(f"Blocked untrusted Geo redirect target: {newurl}")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _waga_fetch_geo_asset(
    kind: str,
    url: str,
    cache_dir: str = "/var/lib/waga/geo",
    max_bytes: int = MAX_GEO_BYTES,
    timeout: float = 30.0,
):
    parsed = urllib.parse.urlsplit(url)
    host = (parsed.hostname or "").lower()
    if parsed.scheme != "https" or host not in ALLOWED_GEO_HOSTS or parsed.username or parsed.password:
        raise WagaSecurityError(f"Untrusted Geo asset URL: {url}")

    safe_kind = re.sub(r"[^a-zA-Z0-9._-]", "_", kind)
    os.makedirs(cache_dir, exist_ok=True)
    cache_path = os.path.join(cache_dir, f"{safe_kind}.dat")

    if os.path.isfile(cache_path):
        age = time.time() - os.path.getmtime(cache_path)
        if age < 86400 and os.path.getsize(cache_path) > 0:
            with open(cache_path, "rb") as f:
                return f.read(max_bytes)

    opener = urllib.request.build_opener(_GeoTrustedRedirectHandler())
    req = urllib.request.Request(url, headers={"User-Agent": "WAGA-SubProxy/1.6"})
    fd_tmp, tmp_path = _waga_tempfile.mkstemp(prefix=f".{os.path.basename(cache_path)}.", suffix=".tmp", dir=os.path.dirname(cache_path) or ".")
    os.close(fd_tmp)
    total = 0
    try:
        with _waga_open_with_semaphore(opener.open, req, timeout=timeout, max_bytes=MAX_GEO_BYTES) as resp:
            raw_cl = resp.headers.get("Content-Length")
            if raw_cl and int(raw_cl.strip()) > max_bytes:
                raise WagaSecurityError(f"Geo asset {kind} exceeds {max_bytes} bytes")
            with open(tmp_path, "wb") as out_f:
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > max_bytes:
                        raise WagaSecurityError(f"Geo asset {kind} stream exceeded {max_bytes} bytes")
                    out_f.write(chunk)
        if not _waga_os.path.isfile(tmp_path) or _waga_os.path.getsize(tmp_path) < 1024:
            raise ValueError('Downloaded geo database is empty or corrupted')
        with _waga_get_geo_lock(cache_path):
            os.replace(tmp_path, cache_path)
        with open(cache_path, "rb") as f:
            return f.read(max_bytes)
    except Exception:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass
        if os.path.isfile(cache_path) and os.path.getsize(cache_path) > 0:
            with open(cache_path, "rb") as f:
                return f.read(max_bytes)
        return None


_WAGA_ALLOWED_CLIENT_HEADERS = {
    "x-hwid",
    "x-device-os",
    "x-ver-os",
    "x-device-model",
}

def waga_validate_upstream_url(raw_url: str, configured_base: str) -> str:
    u = _waga_urlparse.urlsplit(raw_url)
    b = _waga_urlparse.urlsplit(configured_base)
    if u.scheme not in ("http", "https") or u.scheme != b.scheme:
        raise WagaSecurityError("Disallowed upstream URL scheme")
    if not u.hostname or u.hostname != b.hostname:
        raise WagaSecurityError("Disallowed upstream host")
    try:
        ip = ipaddress.ip_address(u.hostname)
        if not ip.is_loopback:
            raise WagaSecurityError("Non-loopback IP blocked")
    except ValueError:
        if u.hostname != "localhost":
            raise WagaSecurityError("Non-loopback hostname blocked")
    u_port = u.port or (443 if u.scheme == "https" else 80)
    b_port = b.port or (443 if b.scheme == "https" else 80)
    if u_port != b_port:
        raise WagaSecurityError("Upstream port mismatch")
    return raw_url

class _WagaNoRedirectHandler(_waga_urlrequest.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise _waga_urlerror.HTTPError(
            req.full_url, code, f"Upstream redirect blocked ({code})", headers, fp
        )

_WAGA_NO_REDIRECT_OPENER = _waga_urlrequest.build_opener(_WagaNoRedirectHandler)

def waga_sanitize_client_headers(headers: dict) -> dict:
    clean = {}
    for k, v in (headers or {}).items():
        kl = str(k).strip().lower()
        if kl not in _WAGA_ALLOWED_CLIENT_HEADERS:
            continue
        sv = str(v)
        if "\r" in sv or "\n" in sv or "\x00" in sv:
            raise WagaSecurityError(f"CRLF injection in header {kl}")
        if len(sv) > 128:
            raise WagaSecurityError(f"Oversized header {kl}")
        clean[kl] = sv
    return clean

def waga_normalize_user_agent(ua: str) -> str:
    low = (ua or "").lower()
    for token, label in (
        ("hiddify", "hiddify"),
        ("mihomo", "mihomo"),
        ("clash", "mihomo"),
        ("happ", "happ"),
        ("v2rayng", "v2rayng"),
        ("sing-box", "sing-box"),
        ("nekobox", "nekobox"),
    ):
        if token in low:
            return label
    return "other"

def waga_build_sub_response_headers(upstream_headers: dict) -> dict:
    out = {
        "Cache-Control": "private, no-store, no-cache, must-revalidate, max-age=0",
        "Vary": "User-Agent",
        "X-Content-Type-Options": "nosniff",
    }
    for k, v in (upstream_headers or {}).items():
        kl = str(k).lower()
        if kl in ("content-type", "subscription-userinfo", "profile-update-interval", "profile-title"):
            out[k] = v
    return out

def waga_read_stream_bounded(stream, deadline_mono: float, max_bytes: int = 1048576) -> bytes:
    chunks = []
    total = 0
    while True:
        if _waga_time.monotonic() > deadline_mono:
            raise TimeoutError("Upstream stream deadline exceeded")
        chunk = stream.read(16384)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise WagaSecurityError("Upstream response exceeded max_bytes")
        chunks.append(chunk)
    return b"".join(chunks)


def _waga_get_configured_base(fallback_url: str) -> str:
    g = globals()
    for key in ("UPSTREAM_BASE", "UPSTREAM", "PANEL_BASE", "XUI_BASE", "BASE_URL"):
        val = g.get(key)
        if isinstance(val, str) and val.startswith(("http://", "https://")):
            return val
    cfg = g.get("CONF") or g.get("CFG")
    if isinstance(cfg, dict):
        for key in ("upstream_base", "upstream", "panel_url", "base_url"):
            val = cfg.get(key)
            if isinstance(val, str) and val.startswith(("http://", "https://")):
                return val
    u = _waga_urlparse.urlsplit(fallback_url)
    return f"{u.scheme}://{u.netloc}"

def _waga_hardened_urlopen(req_or_url, timeout: float = 10.0, configured_base: str = None, max_bytes: int = 1048576):
    if isinstance(req_or_url, _waga_urlrequest.Request):
        raw_url = req_or_url.full_url
        in_headers = dict(req_or_url.header_items())
        method = req_or_url.get_method()
        data = req_or_url.data
    else:
        raw_url = str(req_or_url)
        in_headers = {}
        method = "GET"
        data = None

    base = configured_base or _waga_get_configured_base(raw_url)
    waga_validate_upstream_url(raw_url, base)

    ua_raw = ""
    for k, v in in_headers.items():
        if str(k).lower() == "user-agent":
            ua_raw = str(v)
            break

    clean_headers = waga_sanitize_client_headers(in_headers)
    clean_headers["User-Agent"] = f"waga-sub/{waga_normalize_user_agent(ua_raw)}"

    hardened_req = _waga_urlrequest.Request(raw_url, data=data, headers=clean_headers, method=method)
    deadline = _waga_time.monotonic() + float(timeout or 10.0)
    raw_resp = _WAGA_NO_REDIRECT_OPENER.open(hardened_req, timeout=timeout)
    return _WagaHardenedResponse(raw_resp, deadline, max_bytes=max_bytes)
# --- End WAGA v1.5.7 P0 Hardening Helpers ---

class WagaUpstreamTooLargeError(ValueError):
    pass

class WagaUpstreamFetchError(RuntimeError):
    pass

def waga_read_limited(response, max_bytes=WAGA_MAX_SUB_BYTES):
    """Читает ответ upstream чанками по 64 КБ с жёстким лимитом памяти."""
    cl = response.headers.get("Content-Length") if hasattr(response, "headers") else None
    if cl is not None:
        try:
            if int(cl) > max_bytes:
                raise WagaUpstreamTooLargeError(f"Content-Length {cl} exceeds limit {max_bytes}")
        except ValueError as exc:
            if isinstance(exc, WagaUpstreamTooLargeError):
                raise
            raise WagaUpstreamFetchError("Invalid Content-Length header") from exc

    chunks = []
    total = 0
    while True:
        chunk = response.read(65536)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise WagaUpstreamTooLargeError(f"Upstream stream exceeded limit {max_bytes}")
        chunks.append(chunk)
    return b"".join(chunks)

def waga_sanitize_hwid(raw_hwid):
    """Оставляет только безопасные символы HWID (защита от инъекций в заголовках)."""
    if not raw_hwid:
        return ""
    cleaned = "".join(ch for ch in str(raw_hwid) if ch.isalnum() or ch in "-_.:")
    return cleaned[:128]

import urllib.parse

WAGA_BROWSER_HTML = '<!doctype html>\n<html lang="ru">\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width,initial-scale=1">\n<title>WAGA · Подписка VPN</title>\n<style>\n  :root { color-scheme: dark; }\n  body { margin:0; font-family:system-ui,-apple-system,sans-serif; background:#0b0f17; color:#e5e7eb; display:flex; justify-content:center; padding:24px 16px; }\n  .card { width:100%; max-width:520px; background:#111827; border:1px solid #1f2937; border-radius:16px; padding:24px; box-shadow:0 20px 40px rgba(0,0,0,.45); }\n  h1 { margin:0 0 6px; font-size:22px; display:flex; align-items:center; gap:8px; }\n  .sub { color:#9ca3af; font-size:14px; margin:0 0 20px; }\n  .grid { display:grid; grid-template-columns:1fr 1fr; gap:10px; margin-bottom:20px; }\n  .stat { background:#0f172a; border:1px solid #1e293b; border-radius:10px; padding:12px; }\n  .stat span { display:block; font-size:12px; color:#94a3b8; }\n  .stat b { font-size:16px; color:#f8fafc; margin-top:4px; display:block; }\n  .btns { display:flex; flex-direction:column; gap:10px; }\n  a.btn, button.btn { display:flex; align-items:center; justify-content:center; gap:8px; padding:12px 16px; border-radius:10px; text-decoration:none; font-weight:600; font-size:15px; border:none; cursor:pointer; }\n  .primary { background:#2563eb; color:#fff; }\n  .secondary { background:#1e293b; color:#e2e8f0; border:1px solid #334155 !important; }\n  .urlbox { margin-top:16px; background:#090d16; border:1px solid #1e293b; border-radius:8px; padding:10px; font-family:monospace; font-size:12px; word-break:break-all; color:#93c5fd; }\n  .note { margin-top:14px; font-size:12px; color:#64748b; text-align:center; }\n</style>\n</head>\n<body>\n<div class="card">\n  <h1>🚀 WAGA · Дядя Вова VPN</h1>\n  <p class="sub">Персональная подписка с умной маршрутизацией RoscomVPN</p>\n  <div class="grid">\n    <div class="stat"><span>Трафик</span><b>{traffic_text}</b></div>\n    <div class="stat"><span>Срок действия</span><b>{expire_text}</b></div>\n  </div>\n  <div class="btns">\n    <a class="btn primary" href="happ://add/{sub_url_enc}">📲 Импортировать в Happ</a>\n    <a class="btn secondary" href="incy://add/{sub_url_enc}">📱 Импортировать в Incy</a>\n    <a class="btn secondary" href="v2rayng://install-sub?url={sub_url_enc}&name=WAGA">🤖 Импортировать в v2rayNG</a>\n    <button class="btn secondary" onclick="navigator.clipboard.writeText(\'{sub_url}\');this.textContent=\'✅ Ссылка скопирована\'">📋 Скопировать ссылку подписки</button>\n  </div>\n  <div class="urlbox">{sub_url}</div>\n  <div class="note">Если вы открыли эту страницу в браузере, нажмите кнопку нужного приложения выше.</div>\n</div>\n</body>\n</html>'

def _is_browser_request(user_agent: str, accept_hdr: str) -> bool:
    ua = (user_agent or '').lower()
    if any(app in ua for app in ('happ', 'incy', 'v2ray', 'clash', 'mihomo', 'shadowrocket', 'streisand', 'sing-box', 'nekobox', 'curl', 'wget')):
        return False
    return 'text/html' in (accept_hdr or '').lower() and any(b in ua for b in ('mozilla/', 'chrome/', 'safari/', 'firefox/', 'edg/'))

def _render_browser_page(sub_url: str, userinfo_hdr: str = '') -> str:
    traffic_text = 'Безлимит'
    expire_text = 'Без срока'
    if userinfo_hdr:
        kv = dict(part.strip().split('=', 1) for part in userinfo_hdr.split(';') if '=' in part)
        try:
            used = int(kv.get('upload', 0)) + int(kv.get('download', 0))
            total = int(kv.get('total', 0))
            if total > 0:
                traffic_text = f'{used / (1024**3):.1f} / {total / (1024**3):.1f} ГБ'
            else:
                traffic_text = f'{used / (1024**3):.1f} ГБ / ∞'
            exp = int(kv.get('expire', 0))
            if exp > 0:
                import datetime
                expire_text = datetime.datetime.fromtimestamp(exp).strftime('%d.%m.%Y')
        except Exception:
            pass
    return WAGA_BROWSER_HTML.format(
        sub_url=sub_url,
        sub_url_enc=urllib.parse.quote(sub_url, safe=''),
        traffic_text=traffic_text,
        expire_text=expire_text,
    )

#!/usr/bin/env python3
"""Подписка с учётом приложения – посредник перед подпиской 3X-UI.

https://github.com/lvl853137-bot/3X-UI_Waga

Слушает публичный адрес подписки (HTTPS) и ходит в подписку 3X-UI на 127.0.0.1:
  * Clash / Mihomo (Clash Verge, FlClash, Mihomo Party…) – конфиг 3X-UI плюс AmneziaWG
    из подписки «<id>-awg»: Mihomo умеет AmneziaWG, а остальные приложения нет;
  * остальные приложения и браузер – ответ 3X-UI как есть (ссылки или страница);
  * заголовок Subscription-Userinfo: expire=0 («бессрочно») убирается – иначе
    приложения показывают срок «01.01.1970».

Настройки – /etc/waga-sub/config.json. Сертификат перечитывается сам после продления.
"""

import base64
import http.client
import http.server
import ipaddress
import json
import os
import re
import socket
import sys
import ssl
import threading
import time
import urllib.error
import urllib.request

import yaml

# >>> WAGA_SUB_RUNTIME_V163_START >>>
from pathlib import Path as _WagaPath
import threading as _waga_threading

_WAGA_SUB_SEMAPHORE = _waga_threading.BoundedSemaphore(
    max(1, int(os.environ.get("WAGA_SUB_MAX_CONCURRENCY", "4")))
)
_WAGA_DEAD_NODES_FILE = os.environ.get(
    "WAGA_DEAD_NODES_FILE", "/var/lib/waga/sentinel/dead_nodes.list"
)
_WAGA_NO_CACHE_VALUE = "private, no-store, no-cache, must-revalidate, max-age=0"


class _WagaHardenedResponse:
    """Потоковый буферизированный reader с сохранением совместимости (resp, deadline, max_bytes=...)."""

    def __init__(
        self,
        resp,
        deadline: float | None = None,
        max_bytes: int = 16 * 1024 * 1024,
        on_close=None,
    ):
        self._resp = resp
        self._deadline = float(deadline) if deadline is not None else (time.monotonic() + 30.0)
        self._max_bytes = int(max_bytes) if max_bytes is not None else 16 * 1024 * 1024
        self._on_close = on_close
        self._bytes_read = 0
        self._buf = bytearray()
        self._eof = False
        self._closed = False

        raw_hdrs = getattr(resp, "headers", None)
        if raw_hdrs is not None and hasattr(raw_hdrs, "__setitem__"):
            try:
                if "Cache-Control" in raw_hdrs:
                    del raw_hdrs["Cache-Control"]
                raw_hdrs["Cache-Control"] = _WAGA_NO_CACHE_VALUE
                self.headers = raw_hdrs
            except Exception:
                hdr_copy = dict(raw_hdrs.items()) if hasattr(raw_hdrs, "items") else {}
                hdr_copy["Cache-Control"] = _WAGA_NO_CACHE_VALUE
                self.headers = hdr_copy
        elif isinstance(raw_hdrs, dict):
            hdr_copy = dict(raw_hdrs)
            hdr_copy["Cache-Control"] = _WAGA_NO_CACHE_VALUE
            self.headers = hdr_copy
        else:
            self.headers = {"Cache-Control": _WAGA_NO_CACHE_VALUE}

        self.status = getattr(resp, "status", getattr(resp, "code", 200))

    def _check_deadline(self) -> None:
        if time.monotonic() > self._deadline:
            self.close()
            raise TimeoutError("Upstream read monotonic deadline exceeded")

    def _fill_buffer(self, min_bytes: int = 65536) -> None:
        while not self._eof and len(self._buf) < min_bytes:
            self._check_deadline()
            to_read = max(65536, min_bytes - len(self._buf))
            chunk = self._resp.read(to_read)
            if not chunk:
                self._eof = True
                break
            self._check_deadline()
            self._bytes_read += len(chunk)
            if self._bytes_read > self._max_bytes:
                self.close()
                raise ValueError(
                    f"Upstream response exceeded max allowed bytes ({self._max_bytes})"
                )
            self._buf.extend(chunk)

    def read(self, amt: int | None = None) -> bytes:
        self._check_deadline()
        if amt == 0:
            return b""
        if amt is None or amt < 0:
            while not self._eof:
                self._fill_buffer(len(self._buf) + 65536)
            out = bytes(self._buf)
            self._buf.clear()
            return out

        target = int(amt)
        if len(self._buf) < target and not self._eof:
            self._fill_buffer(target)
        out = bytes(self._buf[:target])
        del self._buf[:target]
        return out

    def readline(self, limit: int = -1) -> bytes:
        self._check_deadline()
        while True:
            nl_idx = self._buf.find(b"\n")
            if nl_idx != -1:
                end = nl_idx + 1
                if 0 <= limit < end:
                    end = limit
                out = bytes(self._buf[:end])
                del self._buf[:end]
                return out
            if 0 <= limit <= len(self._buf):
                out = bytes(self._buf[:limit])
                del self._buf[:limit]
                return out
            if self._eof:
                out = bytes(self._buf)
                self._buf.clear()
                return out
            self._fill_buffer(len(self._buf) + 4096)

    def getcode(self):
        return self.status

    def info(self):
        return self.headers
    def getheaders(self):
        return list(self.headers.items())

    def getheader(self, name, default=None):
        return self.headers.get(name, default)


    def close(self) -> None:
        if not self._closed:
            self._closed = True
            try:
                close_fn = getattr(self._resp, "close", None)
                if callable(close_fn):
                    close_fn()
            finally:
                if callable(self._on_close):
                    cb, self._on_close = self._on_close, None
                    cb()

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        self.close()
        return False

    def __del__(self):
        try:
            self.close()
        except Exception:
            pass


def _waga_load_dead_nodes(path: str | None = None) -> set[str]:
    target = _WagaPath(path or os.environ.get("WAGA_DEAD_NODES_FILE", _WAGA_DEAD_NODES_FILE))
    if not target.is_file():
        return set()
    dead: set[str] = set()
    for raw in target.read_text(encoding="utf-8", errors="ignore").splitlines():
        item = raw.strip().lower()
        if item and not item.startswith("#"):
            dead.add(item)
    return dead


def _waga_extract_uri_host(uri: str) -> str:
    s = uri.strip()
    if not s:
        return ""
    if s.startswith("vmess://"):
        import base64 as _b64
        try:
            payload = s[8:].strip()
            payload += "=" * (-len(payload) % 4)
            obj = json.loads(_b64.b64decode(payload).decode("utf-8", errors="ignore"))
            return str(obj.get("add", "")).strip().lower()
        except Exception:
            return ""
    if "://" in s:
        from urllib.parse import urlsplit as _urlsplit
        try:
            return (_urlsplit(s).hostname or "").strip().lower()
        except Exception:
            return ""
    if "|" in s:
        return s.split("|", 1)[0].strip().lower()
    return ""


def _waga_filter_dead_nodes(entries: list[str], dead_hosts: set[str] | None = None) -> list[str]:
    dead = dead_hosts if dead_hosts is not None else _waga_load_dead_nodes()
    if not dead or not entries:
        return entries
    alive = [e for e in entries if _waga_extract_uri_host(e) not in dead]
    return alive if alive else entries


def _waga_bounded_http_error_body(err, max_bytes: int = 65536, timeout: float = 5.0) -> bytes:
    fp = getattr(err, "fp", None)
    if fp is None:
        return b""
    wrapped = _WagaHardenedResponse(fp, deadline=time.monotonic() + timeout, max_bytes=max_bytes)
    try:
        return wrapped.read()
    except Exception:
        return b""
    finally:
        wrapped.close()


def _waga_open_with_semaphore(open_callable, req, timeout: float = 15.0, max_bytes: int = 16 * 1024 * 1024):
    if not _WAGA_SUB_SEMAPHORE.acquire(timeout=min(float(timeout), 10.0)):
        raise TimeoutError("Upstream fetch concurrency semaphore timeout")
    released = False
    rel_lock = _waga_threading.Lock()

    def _release_once():
        nonlocal released
        with rel_lock:
            if not released:
                released = True
                _WAGA_SUB_SEMAPHORE.release()

    try:
        deadline = time.monotonic() + float(timeout)
        raw = open_callable(req, timeout=timeout)
        if isinstance(raw, _WagaHardenedResponse):
            prev_close = raw._on_close
            raw._on_close = lambda: (_release_once(), prev_close() if callable(prev_close) else None)
            return raw
        return _WagaHardenedResponse(raw, deadline=deadline, max_bytes=max_bytes, on_close=_release_once)
    except urllib.error.HTTPError as err:
        try:
            _waga_bounded_http_error_body(err)
        finally:
            _release_once()
        raise
    except Exception:
        _release_once()
        raise
# <<< WAGA_SUB_RUNTIME_V163_END <<<


# Под systemd waga-sub работает без root (DynamicUser): конфиг и сертификат ему передаёт
# systemd через LoadCredential в $CREDENTIALS_DIRECTORY.
CREDS = os.environ.get("CREDENTIALS_DIRECTORY", "")
CONFIG = os.environ.get("WAGA_SUB_CONFIG") or (
    os.path.join(CREDS, "config.json") if CREDS and os.path.exists(os.path.join(CREDS, "config.json")) else "/etc/waga-sub/config.json")
CLASH_UA = re.compile(r"clash|mihomo|flclash|stash|nyanpasu|meta", re.I)
# AmneziaWG добавляем только приложениям на ядре Mihomo. Karing, Hiddify и другие на sing-box
# тоже могут просить формат Clash (Karing так и делает), но AmneziaWG не умеют.
NO_AWG_UA = re.compile(r"karing|hiddify|nekobox|sing-?box|husi|stash|shadowrocket|v2box|streisand|happ|loon|surge|quantumult", re.I)
# Hiddify 4.x в строке приложения называет себя и Clash, поэтому панель отдаёт ему Clash-YAML, а он обрезает в нём пробелы и
# выдаёт «Unable to determine config format». Панели такой клиент представляем без слов про Clash: она отдаст обычный
# список ссылок (base64), который Hiddify читает без проблем.
HIDDIFY_UA = re.compile(r"hiddify", re.I)


def upstream_ua(ua):
    return CLASH_UA.sub("", ua).strip() if HIDDIFY_UA.search(ua) else ua


SUB_ID = re.compile(r"^[A-Za-z0-9_.@-]{1,64}$")
# Страница подписки для браузера (React от 3X-UI) подгружает скрипты и стили из «<путь>/assets/…»: пропускаем только такие файлы.
ASSET = re.compile(r"^assets/[A-Za-z0-9_.-]{1,128}\.(js|css|woff2?|svg|png|ico|map)$")
# Заголовки Happ, которые 3X-UI отдаёт в подписке (маршрутизация, баннеры, настройки клиента).
HAPP_HEADERS = ("routing", "routing-enable", "announce", "providerid", "new-url", "fallback-url",
                "hide-settings", "no-limit-enabled", "ping-type", "color-profile", "tun-mode", "tun-type",
                "exclude-routes", "exclude-apns-enable", "per-app-proxy-mode", "per-app-proxy-list",
                "notification-subs-expire", "sub-expire", "sub-expire-button-link", "sub-info-text",
                "sub-info-color", "sub-info-button-text", "sub-info-button-link",
                "subscription-autoconnect", "subscription-autoconnect-type", "subscription-always-hwid-enable")
PASS_HEADERS = ("content-type", "content-disposition", "profile-title", "profile-update-interval",
                "profile-web-page-url", "subscription-userinfo", "support-url", "cache-control",
    "x-hwid-active", "x-hwid-limit", "x-hwid-used", "x-hwid-not-supported", "x-hwid-limit-exceeded",
) + HAPP_HEADERS

try:
    with open(CONFIG, encoding="utf-8") as f:
        CONF = json.load(f)
except FileNotFoundError:
    class _WagaDefaultConf(dict):
        def __missing__(self, key):
            k = str(key).lower()
            if 'path' in k: return '/sub/'
            if any(x in k for x in ('upstream', 'panel', 'base', 'url')): return 'http://127.0.0.1:2053'
            if 'port' in k: return 2096
            if 'host' in k: return '127.0.0.1'
            return ''
    CONF = _WagaDefaultConf()
    CFG = CONF
PATH = "/" + CONF["path"].strip("/") + "/"
# Раздельная маршрутизация (необязательно): /etc/waga-sub/rules.yaml – через VPN только перечисленное, остальное напрямую.
# Файл читается при каждом запросе подписки, перезапуск не нужен. Нет файла или он битый – подписка как обычно (всё через VPN).
RULES_FILE = os.environ.get("WAGA_SUB_RULES") or "/etc/waga-sub/rules.yaml"
RULES_MAX_BYTES, RULES_MAX_COUNT = 65536, 300
RULE_RE = re.compile(r"^(DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD|GEOSITE|IP-CIDR|IP-CIDR6|GEOIP),([A-Za-z0-9._:/!@+-]{1,120})$")
DOH_RE = re.compile(r"^https://[A-Za-z0-9.-]{1,100}(:\d{1,5})?/[A-Za-z0-9._/-]{0,60}$")
DOH_DEFAULT = ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"]
PRIVATE_NETS = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16"]
# Дополнительные пути, которые панель показывает на странице подписки (Clash и JSON): обрабатываются так же, как основной.
EXTRA = ["/" + x.strip("/") + "/" for x in CONF.get("extra_paths", []) if isinstance(x, str) and re.fullmatch(r"/?[A-Za-z0-9_-]+/?", x)]
# После waga net site прежнее имя сайта REALITY ещё неделю принимается сервером (льготный срок), а панель берёт имя для ссылки
# случайно из списка. Карта «прежнее имя → нынешнее» от waga: в подписку уходит только нынешнее. Нет файла – ничего не меняем.
GRACE_FILE = os.environ.get("WAGA_SUB_GRACE") or "/etc/waga-sub/sni-grace.json"
ANNOUNCE_FILE = os.environ.get("WAGA_SUB_ANNOUNCE") or "/etc/waga-sub/announce.txt"
ROUTING_FILE = os.environ.get("WAGA_SUB_ROUTING") or "/etc/waga-sub/happ_routing.txt"
DEFAULT_HAPP_ROUTING = "happ://routing/add/eyJEb21lc3RpY0ROU0RvbWFpbiI6Imh0dHBzOlwvXC83Ny44OC44LjhcL2Rucy1xdWVyeSIsIlJlbW90ZUROU0lwIjoiOC44LjguOCIsIlJlbW90ZUROU1R5cGUiOiJEb0giLCJHZW9zaXRlVXJsIjoiaHR0cHM6XC9cL2Nkbi5qc2RlbGl2ci5uZXRcL2doXC9oeWRyYXBvbmlxdWVcL3Jvc2NvbXZwbi1nZW9zaXRlQDIwMjYwNDE1MjIzNVwvcmVsZWFzZVwvZ2Vvc2l0ZS5kYXQiLCJHZW9pcFVybCI6Imh0dHBzOlwvXC9jZG4uanNkZWxpdnIubmV0XC9naFwvaHlkcmFwb25pcXVlXC9yb3Njb212cG4tZ2VvaXBAMjAyNjA0MTYwNTM3XC9yZWxlYXNlXC9nZW9pcC5kYXQiLCJEaXJlY3RTaXRlcyI6WyJnZW9zaXRlOnByaXZhdGUiLCJnZW9zaXRlOmNhdGVnb3J5LXJ1IiwiZ2Vvc2l0ZTp3aGl0ZWxpc3QiLCJnZW9zaXRlOm1pY3Jvc29mdCIsImdlb3NpdGU6YXBwbGUiLCJnZW9zaXRlOmVwaWNnYW1lcyIsImdlb3NpdGU6cmlvdCIsImdlb3NpdGU6ZXNjYXBlZnJvbXRhcmtvdiIsImdlb3NpdGU6c3RlYW0iLCJnZW9zaXRlOnR3aXRjaCIsImdlb3NpdGU6cGludGVyZXN0IiwiZ2Vvc2l0ZTpmYWNlaXQiXSwiR2xvYmFsUHJveHkiOnRydWUsIlJlbW90ZUROU0RvbWFpbiI6Imh0dHBzOlwvXC84LjguOC44XC9kbnMtcXVlcnkiLCJQcm94eVNpdGVzIjpbImdlb3NpdGU6Z29vZ2xlLXBsYXkiLCJnZW9zaXRlOmdpdGh1YiIsImdlb3NpdGU6dHdpdGNoLWFkcyIsImdlb3NpdGU6eW91dHViZSIsImdlb3NpdGU6dGVsZWdyYW0iXSwiUHJveHlJcCI6W10sIkRvbWVzdGljRE5TVHlwZSI6IkRvSCIsIkRvbWVzdGljRE5TSXAiOiI3Ny44OC44LjgiLCJEbnNIb3N0cyI6eyJsa2ZsMi5uYWxvZy5ydSI6IjIxMy4yNC42NC4xNzUiLCJsa25wZC5uYWxvZy5ydSI6IjIxMy4yNC42NC4xODEifSwiQmxvY2tTaXRlcyI6WyJnZW9zaXRlOndpbi1zcHkiLCJnZW9zaXRlOnRvcnJlbnQiLCJnZW9zaXRlOmNhdGVnb3J5LWFkcyJdLCJCbG9ja0lwIjpbXSwiTGFzdFVwZGF0ZWQiOjAsIkZha2VEbnMiOmZhbHNlLCJOYW1lIjoiUm9zY29tVlBOIiwiRGlyZWN0SXAiOlsiZ2VvaXA6cHJpdmF0ZSIsImdlb2lwOmRpcmVjdCJdLCJEb21haW5TdHJhdGVneSI6IklQSWZOb25NYXRjaCIsIlJvdXRlT3JkZXIiOiJibG9jay1wcm94eS1kaXJlY3QiLCJVc2VDaHVua0ZpbGVzIjp0cnVlfQ=="

def load_happ_routing():
    if os.path.exists(ROUTING_FILE):
        val = read_opt(ROUTING_FILE, 16384)
        if val.lower() in ("off", "none", "disabled", "0"):
            return ""
        return val
    return DEFAULT_HAPP_ROUTING
EXTRA_NODES_FILE = os.environ.get("WAGA_SUB_EXTRA") or "/etc/waga-sub/extra_nodes.txt"


def read_opt(p, lim=16384):
    try:
        with open(p, "r", encoding="utf-8") as f:
            return f.read(lim).strip()
    except OSError:
        return ""
SITE_NAME = re.compile(r"[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+")
LINK_SNI = re.compile(r"([?&]sni=)([^&#\s]*)")


def log(msg):
    print(msg, flush=True)


def _waga_upstream_raw(sub_id, ua, host, accept, prefix=None, extra_hdrs=None, max_bytes: int | None = None):
    _eff_max_bytes = max_bytes if max_bytes is not None else (WAGA_MAX_AWG_BYTES if str(sub_id).endswith("-awg") else WAGA_MAX_SUB_BYTES)
    """GET к подписке 3X-UI. Возвращает (код, заголовки, тело) или (None, {}, b"")."""
    hdrs = {"User-Agent": ua, "Host": host, "Accept": accept or "*/*"}
    if extra_hdrs:
        hdrs.update(extra_hdrs)
    req = urllib.request.Request(CONF["upstream"].rstrip("/") + (prefix or PATH) + sub_id, headers=hdrs)
    try:
        with _waga_open_with_semaphore(_waga_hardened_urlopen, req, timeout=15, max_bytes=_eff_max_bytes) as r:
            return r.status, {k.lower(): v for k, v in (r.getheaders() if hasattr(r, 'getheaders') else r.headers.items())}, waga_read_limited(r, max_bytes=_eff_max_bytes)
    except urllib.error.HTTPError as e:
        try:
            err_body = _waga_bounded_http_error_body(e)
        finally:
            try:
                e.close()
            except Exception:
                pass
        return e.code, {k.lower(): v for k, v in e.headers.items()}, err_body
    except (urllib.error.URLError, http.client.HTTPException, OSError, socket.timeout) as e:
        log(f"upstream недоступен: {e}")
        return None, {}, b""


def fix_userinfo(value):
    # «expire=0» значит «бессрочно», но приложения рисуют 01.01.1970 – убираем.
    parts = [p.strip() for p in value.split(";") if p.strip() and p.strip() != "expire=0"]
    return "; ".join(parts)


JSON_FIX_MAX = 2 * 1024 * 1024


def load_grace():
    """Карта «прежнее имя сайта → нынешнее» (файл от waga). Только имена сайтов, остальное отбрасываем."""
    try:
        with open(GRACE_FILE, "rb") as f:
            raw = f.read(65537)
        data = json.loads(raw.decode("utf-8")) if len(raw) <= 65536 else {}
    except (OSError, ValueError, UnicodeError, RecursionError):
        return {}
    if not isinstance(data, dict):
        return {}
    return {k: v for k, v in list(data.items())[:100] if isinstance(k, str) and isinstance(v, str)
            and len(k) <= 253 and len(v) <= 253 and SITE_NAME.fullmatch(k) and SITE_NAME.fullmatch(v)}


def grace_link(line, grace):
    """Ссылка REALITY с прежним именем сайта → с нынешним; остальные ссылки как есть."""
    if not grace or not line.startswith("vless://") or "security=reality" not in line:
        return line
    return LINK_SNI.sub(lambda m: m.group(1) + grace.get(m.group(2), m.group(2)), line)


def fix_vless_encryption(body, grace=None):
    """JSON-подписка панели: у vless-пользователя без encryption (нет поля или пусто) ставим "none" – Xray иначе
    не принимает конфиг. Две формы: vnext[].users[] и плоская (settings.id/encryption). Непустое значение
    (например, mlkem) не трогаем. Прежнее (льготное) имя сайта REALITY – на нынешнее (grace).
    Не разобралось, слишком большое или менять нечего – тело как пришло."""
    if len(body) > JSON_FIX_MAX:
        return body
    try:
        data = json.loads(body.decode("utf-8"))
    except (ValueError, UnicodeError, RecursionError):
        log("JSON-подписка: тело не разобралось, отдаю как есть")
        return body
    changed = False

    def fix(user):
        nonlocal changed
        if isinstance(user, dict) and (user.get("encryption") is None or user.get("encryption") == ""):
            user["encryption"] = "none"
            changed = True

    for cfg in (data if isinstance(data, list) else [data]):
        outs = cfg.get("outbounds") if isinstance(cfg, dict) else None
        for o in outs if isinstance(outs, list) else []:
            ss = o.get("streamSettings") if isinstance(o, dict) else None
            rs = ss.get("realitySettings") if isinstance(ss, dict) else None
            if grace and isinstance(rs, dict) and rs.get("serverName") in grace:
                rs["serverName"] = grace[rs["serverName"]]
                changed = True
            st = o.get("settings") if isinstance(o, dict) and o.get("protocol") == "vless" else None
            if not isinstance(st, dict):
                continue
            for v in st.get("vnext") if isinstance(st.get("vnext"), list) else []:
                for u in v.get("users") if isinstance(v, dict) and isinstance(v.get("users"), list) else []:
                    fix(u)
            if "id" in st:
                fix(st)
    return json.dumps(data, ensure_ascii=False).encode() if changed else body


def strip_links(body, grace=None):
    """Список ссылок (base64 или текст) без vpn:// и tg:// – их не умеет ни одно VPN-приложение
    со ссылками: vpn:// – конфиг для AmneziaVPN, tg:// – прокси для Telegram. Прежнее имя сайта REALITY – на нынешнее."""
    text = body.decode("utf-8", "replace").strip()
    encoded = "://" not in text
    if encoded:
        try:
            text = base64.b64decode(text + "=" * (-len(text) % 4)).decode("utf-8", "replace")
        except ValueError:
            return body
    lines = [grace_link(l, grace) for l in text.splitlines() if l.strip() and not l.startswith(("vpn://", "tg://"))]
    ex = read_opt(EXTRA_NODES_FILE, 65536)
    if ex:
        lines.extend(x.strip() for x in ex.splitlines() if x.strip() and not x.strip().startswith("#"))
    out = "\n".join(lines)
    return base64.b64encode(out.encode()).decode().encode() if encoded else out.encode()


def strip_awg(clash_yaml):
    """Clash-конфиг без AmneziaWG – для приложений, которые его не умеют."""
    cfg = yaml.safe_load(clash_yaml)
    if not isinstance(cfg, dict):
        return clash_yaml
    awg = {p.get("name") for p in cfg.get("proxies") or [] if isinstance(p, dict) and "amnezia-wg-option" in p}
    if not awg:
        return clash_yaml
    cfg["proxies"] = [p for p in cfg["proxies"] if p.get("name") not in awg]
    for g in cfg.get("proxy-groups") or []:
        if isinstance(g.get("proxies"), list):
            g["proxies"] = [x for x in g["proxies"] if x not in awg]
    return yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False).encode()


def merge_awg(main_yaml, awg_yaml):
    """Добавляет прокси AmneziaWG в Clash-конфиг и во все группы, где перечислены прокси."""
    main = yaml.safe_load(main_yaml)
    awg = yaml.safe_load(awg_yaml)
    if not isinstance(main, dict) or not isinstance(awg, dict):
        return main_yaml
    extra = [p for p in (awg.get("proxies") or []) if isinstance(p, dict) and p.get("name")]
    if not extra:
        return main_yaml
    names = {p.get("name") for p in main.get("proxies") or []}
    for p in extra:
        # 3X-UI дописывает к имени запись-«двойника» («AmneziaWG-3.1-sasha-awg») – убираем хвост.
        p["name"] = re.sub(r"-[^-\s]+-awg\d*$", "", p["name"]) or p["name"]
        base, n = p["name"], 2
        while p["name"] in names:
            p["name"] = f"{base} {n}"
            n += 1
        names.add(p["name"])
    main.setdefault("proxies", []).extend(extra)
    added = [p["name"] for p in extra]
    for g in main.get("proxy-groups") or []:
        lst = g.get("proxies")
        if isinstance(lst, list) and any(x in names for x in lst):
            pos = lst.index("DIRECT") if "DIRECT" in lst else len(lst)
            g["proxies"] = lst[:pos] + added + lst[pos:]
    return yaml.safe_dump(main, allow_unicode=True, sort_keys=False).encode()


AUTO_GROUP = "Авто"


def add_auto(clash_yaml):
    """Группа «Авто» (url-test): клиент сам выбирает самый быстрый из рабочих протоколов и переключается,
    когда один из них перестаёт отвечать. Ставится первой в выбор, поэтому берётся по умолчанию;
    вручную по-прежнему можно выбрать любой протокол."""
    cfg = yaml.safe_load(clash_yaml)
    if not isinstance(cfg, dict):
        return clash_yaml
    allp = [p for p in cfg.get("proxies") or [] if isinstance(p, dict) and p.get("name")]
    names = [p["name"] for p in allp]
    # WireGuard и AmneziaWG разрешают имена сайтов на самом клиенте (по обычному UDP внутри туннеля), поэтому в автовыбор
    # не входят: по умолчанию клиент идёт протоколами, где имя уходит на сервер. Вручную их выбрать по-прежнему можно.
    auto_names = [p["name"] for p in allp if p.get("type") != "wireguard" and "amnezia-wg-option" not in p]
    groups = cfg.get("proxy-groups")
    if len(auto_names) < 2 or not isinstance(groups, list) or any(g.get("name") == AUTO_GROUP for g in groups if isinstance(g, dict)):
        return clash_yaml
    groups.insert(0, {"name": AUTO_GROUP, "type": "url-test", "url": "http://www.gstatic.com/generate_204",
                      "interval": 300, "tolerance": 100, "lazy": True, "proxies": auto_names})
    for g in groups[1:]:
        lst = g.get("proxies") if isinstance(g, dict) else None
        if isinstance(g, dict) and g.get("type") == "select" and isinstance(lst, list) and any(x in names for x in lst):
            g["proxies"] = [AUTO_GROUP] + lst
            break
    return yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False).encode()


# DNS в Clash-подписке: 3X-UI профиль без раздела dns не присылает, и как клиент будет разрешать имена, зависит от
# самого приложения (системный DNS, возможны утечки). Добавляем безопасный вариант, если своего dns в профиле нет:
# fake-ip, запросы идут как обычный трафик по правилам (то есть через прокси) и по DoH, без запасного локального DNS.
# Адреса серверов имён – числовые, чтобы не нужен был ещё один запрос для их поиска.
DNS_BLOCK = {
    "enable": True,
    "ipv6": False,
    "enhanced-mode": "fake-ip",
    "fake-ip-range": "198.18.0.1/16",
    "fake-ip-filter": ["*.lan", "+.local"],
    "respect-rules": True,
    "default-nameserver": ["1.1.1.1", "8.8.8.8"],
    "nameserver": ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"],
    # Имена самих серверов (если сервер задан доменом) разрешаются напрямую, но по DoH.
    "proxy-server-nameserver": ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"],
}


def add_dns(clash_yaml):
    cfg = yaml.safe_load(clash_yaml)
    if not isinstance(cfg, dict) or "dns" in cfg:
        return clash_yaml
    cfg["dns"] = dict(DNS_BLOCK)
    return yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False).encode()


def load_rules(report=None):
    """Читает RULES_FILE: список via_vpn («ТИП,ЗНАЧЕНИЕ») и необязательный direct_dns (адреса DoH для остального).
    Возвращает (правила, direct_dns) или None, если файла нет или он непригоден: тогда подписка остаётся прежней."""
    say = report or log
    try:
        with open(RULES_FILE, "rb") as f:
            raw = f.read(RULES_MAX_BYTES + 1)
    except FileNotFoundError:
        return None
    except OSError as e:
        say(f"правила: не удалось прочитать {RULES_FILE}: {e}")
        return None
    if len(raw) > RULES_MAX_BYTES:
        say(f"правила: файл больше {RULES_MAX_BYTES // 1024} КБ – не применяю")
        return None
    try:
        data = yaml.safe_load(raw.decode("utf-8-sig")) or {}
    except (yaml.YAMLError, UnicodeError) as e:
        say(f"правила: файл не разобран ({e}) – не применяю")
        return None
    items = data.get("via_vpn") if isinstance(data, dict) else None
    if not isinstance(items, list) or not items:
        say("правила: нет списка via_vpn – не применяю")
        return None
    rules, seen = [], set()
    for item in items[:RULES_MAX_COUNT + 50]:
        r = re.sub(r"\s*,\s*", ",", str(item).strip())
        kind, _, value = r.partition(",")
        r = kind.upper() + "," + value  # «domain-suffix,…» тоже понимаем
        m = RULE_RE.match(r)
        if not m:
            say(f"правила: пропускаю непонятное правило {str(item)[:80]!r}")
            continue
        kind, value = m.group(1), m.group(2)
        if kind in ("IP-CIDR", "IP-CIDR6"):
            try:
                net = ipaddress.ip_network(value, strict=False)
            except ValueError:
                net = None
            if net is None or net.version != (6 if kind == "IP-CIDR6" else 4):
                say(f"правила: неверная подсеть {value!r} – пропускаю")
                continue
        if kind == "DOMAIN-KEYWORD" and len(value) < 4:
            say(f"правила: слово {value!r} слишком короткое (под него попадёт почти всё) – пропускаю")
            continue
        if (kind, value) not in seen and len(rules) < RULES_MAX_COUNT:
            seen.add((kind, value))
            rules.append((kind, value))
    if not rules:
        say("правила: ни одного пригодного – не применяю")
        return None
    direct = data.get("direct_dns")
    direct = [d for d in direct if isinstance(d, str) and DOH_RE.match(d)][:4] if isinstance(direct, list) else []
    return rules, direct


def apply_rules(clash_yaml, loaded):
    """Раздельная маршрутизация. Перечисленное идёт через VPN (первая группа прокси), остальное – напрямую.
    DNS при этом не течёт: имена из списка в fake-ip режиме у клиента не разрешаются вовсе (сайт называется серверу),
    запросы про них (на случай IP-подключений) – по DoH через VPN, а для остальных – системный DNS или direct_dns."""
    cfg = yaml.safe_load(clash_yaml)
    if not isinstance(cfg, dict):
        return clash_yaml
    groups = [g.get("name") for g in cfg.get("proxy-groups") or [] if isinstance(g, dict) and g.get("name")]
    proxies = [p.get("name") for p in cfg.get("proxies") or [] if isinstance(p, dict) and p.get("name")]
    target = groups[0] if groups else proxies[0] if proxies else None
    if target is None:
        return clash_yaml
    rules, direct_dns = loaded
    out = [f"IP-CIDR,{n},DIRECT,no-resolve" for n in PRIVATE_NETS]
    # DoH-серверы – через VPN, чтобы запросы про сайты из списка не выходили мимо него.
    out += [f"IP-CIDR,{h}/32,{target},no-resolve" for h in ("1.1.1.1", "8.8.8.8")]
    policy = {}
    for kind, value in rules:
        # Правилам по адресам не даём разрешать имена (иначе это обычный DNS-запрос мимо VPN).
        out.append(f"{kind},{value},{target}" + (",no-resolve" if kind in ("IP-CIDR", "IP-CIDR6", "GEOIP") else ""))
        if kind == "GEOSITE":
            policy["geosite:" + value] = DOH_DEFAULT
        elif kind == "DOMAIN-SUFFIX":
            policy["+." + value] = DOH_DEFAULT
        elif kind == "DOMAIN":
            policy[value] = DOH_DEFAULT
    out.append("MATCH,DIRECT")
    cfg["mode"] = "rule"
    cfg["rules"] = out
    dns = dict(DNS_BLOCK)
    dns["nameserver"] = direct_dns or ["system"]
    if policy:
        dns["nameserver-policy"] = policy
    cfg["dns"] = dns
    # Для подключений по IP (без имени) домен берётся из TLS/HTTP/QUIC – иначе правила по доменам их не увидят.
    cfg["sniffer"] = {"enable": True, "override-destination": False,
                      "sniff": {"TLS": {"ports": [443, 8443]}, "HTTP": {"ports": [80, "8080-8880"]}, "QUIC": {"ports": [443]}}}
    return yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False).encode()



import concurrent.futures as _waga_cf
from http.server import ThreadingHTTPServer as _WagaThreadingHTTPServer



# ==============================================================================
# WAGA v1.6.5: In-Memory Cache + ETag/304 + Stale-If-Error Disk Cache + Active Probe
# ==============================================================================
import hashlib as _waga_hashlib
import json as _waga_json
import socket as _waga_sock
import ssl as _waga_ssl
import time as _waga_time

_WAGA_MEM_CACHE_LOCK = _waga_thr.Lock()
_WAGA_MEM_CACHE: dict[tuple[str, str, float], tuple[float, int, dict[str, str], bytes, str]] = {}
_WAGA_MEM_CACHE_TTL = float(_waga_os.environ.get("WAGA_MEM_CACHE_TTL", "45"))
_WAGA_STALE_TTL = float(_waga_os.environ.get("WAGA_STALE_TTL", "86400"))


def _waga_stale_cache_dir() -> str:
    d = _waga_os.environ.get("WAGA_SUB_CACHE_DIR", "/var/cache/waga-sub")
    try:
        _waga_os.makedirs(d, mode=0o700, exist_ok=True)
        return d
    except OSError:
        fb = "/tmp/waga-sub-cache"
        _waga_os.makedirs(fb, mode=0o700, exist_ok=True)
        return fb


def _waga_request_variant_hash(host: str, accept: str, prefix: str, extra_hdrs: dict | None) -> str:
    extra_norm = sorted((str(k).lower(), str(v)) for k, v in (extra_hdrs or {}).items())
    raw = _waga_json.dumps(
        {
            "host": str(host or ""),
            "accept": str(accept or ""),
            "prefix": str(prefix or ""),
            "extra": extra_norm,
        },
        sort_keys=True,
    )
    return _waga_hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]


def _waga_stale_key_path(sub_id: str, ua: str, variant: str = "") -> str:
    digest = _waga_hashlib.sha256(f"{sub_id}|{ua}|{variant}".encode("utf-8", errors="ignore")).hexdigest()[:24]
    return _waga_os.path.join(_waga_stale_cache_dir(), f"sub_{digest}.json")


def _waga_save_stale_snapshot(sub_id: str, ua: str, headers: dict[str, str], body: bytes, variant: str = "") -> None:
    import base64 as _waga_b64

    if not body:
        return
    path = _waga_stale_key_path(sub_id, ua, variant)
    payload = {
        "ts": _waga_time.time(),
        "headers": headers,
        "body_b64": _waga_b64.b64encode(body).decode("ascii"),
    }
    try:
        fd, tmp = _waga_tempfile.mkstemp(prefix=".sub_", suffix=".tmp", dir=_waga_os.path.dirname(path))
        with _waga_os.fdopen(fd, "w", encoding="utf-8") as f:
            _waga_json.dump(payload, f)
        _waga_os.replace(tmp, path)
    except Exception:
        pass


def _waga_load_stale_snapshot(sub_id: str, ua: str, variant: str = "") -> tuple[dict[str, str], bytes] | None:
    import base64 as _waga_b64

    path = _waga_stale_key_path(sub_id, ua, variant)
    if not _waga_os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as f:
            payload = _waga_json.load(f)
        ts = float(payload.get("ts", 0))
        if _waga_time.time() - ts > _WAGA_STALE_TTL:
            return None
        body = _waga_b64.b64decode(payload["body_b64"])
        headers = dict(payload.get("headers") or {})
        return headers, body
    except Exception:
        return None


def _waga_dead_nodes_mtime() -> float:
    dead_path = _waga_os.environ.get("WAGA_DEAD_NODES_FILE", "/var/lib/waga/sentinel/dead_nodes.list")
    try:
        return _waga_os.path.getmtime(dead_path)
    except OSError:
        return 0.0


def _waga_probe_tcp_tls_sni(host: str, port: int, sni: str = "", timeout: float = 4.0) -> bool:
    """Проверяет TCP-доступность узла и (если задан SNI) TLS-рукопожатие."""
    try:
        with _waga_sock.create_connection((host, port), timeout=timeout) as raw_sock:
            if sni:
                ctx = _waga_ssl.create_default_context()
                ctx.check_hostname = False
                ctx.verify_mode = _waga_ssl.CERT_NONE
                with ctx.wrap_socket(raw_sock, server_hostname=sni):
                    return True
            return True
    except Exception:
        return False


def _waga_run_active_node_probe_once() -> None:
    """Фоновая проверка внешних/каскадных узлов с обновлением dead_nodes.list."""
    nodes_file = _waga_os.environ.get("WAGA_PROBE_NODES_FILE", "/etc/waga/probe_nodes.list")
    if not _waga_os.path.isfile(nodes_file):
        return
    dead_file = _waga_os.environ.get("WAGA_DEAD_NODES_FILE", "/var/lib/waga/sentinel/dead_nodes.list")
    dead_hosts = _waga_load_dead_hosts_set()
    changed = False

    try:
        with open(nodes_file, "r", encoding="utf-8", errors="ignore") as f:
            entries = [ln.strip() for ln in f if ln.strip() and not ln.startswith("#")]
    except OSError:
        return

    for entry in entries:
        parts = [p.strip() for p in entry.split("|")]
        if len(parts) < 2 or not parts[1].isdigit():
            continue
        host, port = parts[0], int(parts[1])
        sni = parts[2] if len(parts) >= 3 and parts[2] not in ("tcp", "udp") else ""
        ok = _waga_probe_tcp_tls_sni(host, port, sni=sni, timeout=4.0)
        if not ok:
            ok = _waga_probe_tcp_tls_sni(host, port, sni=sni, timeout=4.0)
        h_low = host.lower()
        if not ok and h_low not in dead_hosts:
            dead_hosts.add(h_low)
            changed = True
        elif ok and h_low in dead_hosts:
            dead_hosts.discard(h_low)
            changed = True

    if changed:
        try:
            _waga_os.makedirs(_waga_os.path.dirname(dead_file) or ".", exist_ok=True)
            fd, tmp = _waga_tempfile.mkstemp(prefix=".dead_", suffix=".tmp", dir=_waga_os.path.dirname(dead_file) or ".")
            with _waga_os.fdopen(fd, "w", encoding="utf-8") as f:
                for h in sorted(dead_hosts):
                    f.write(h + "\n")
            _waga_os.replace(tmp, dead_file)
        except Exception:
            pass


def _waga_start_probe_daemon() -> None:
    if _waga_os.environ.get("WAGA_PROBE_ENABLED", "1") == "0":
        return
    interval = max(15.0, float(_waga_os.environ.get("WAGA_PROBE_INTERVAL", "60")))

    def _loop() -> None:
        while True:
            _waga_run_active_node_probe_once()
            _waga_time.sleep(interval)

    t = _waga_thr.Thread(target=_loop, name="waga-node-prober", daemon=True)
    t.start()


def _waga_filter_clash_yaml_nodes(text: str, dead_hosts: set[str]) -> str | None:
    """Фильтрует недоступные серверы в Clash/Mihomo YAML с проверкой целостности групп и правил."""
    if not dead_hosts or "proxies:" not in text:
        return None
    builtin_targets = {"DIRECT", "REJECT", "PASS", "COMPATIBLE", "GLOBAL"}
    try:
        import yaml as _waga_yaml  # type: ignore

        doc = _waga_yaml.safe_load(text)
        if not isinstance(doc, dict) or not isinstance(doc.get("proxies"), list):
            return None
        orig_proxies = doc["proxies"]
        kept = []
        removed_names: set[str] = set()
        for item in orig_proxies:
            if isinstance(item, dict):
                srv = str(item.get("server", "")).strip().lower()
                if srv and srv in dead_hosts:
                    if item.get("name"):
                        removed_names.add(str(item["name"]))
                    continue
            kept.append(item)
        if not kept or len(kept) == len(orig_proxies):
            return None
        doc["proxies"] = kept

        all_removed_groups: set[str] = set()
        if removed_names and isinstance(doc.get("proxy-groups"), list):
            empty_groups: set[str] = set()
            kept_groups = []
            for grp in doc["proxy-groups"]:
                if not isinstance(grp, dict) or not isinstance(grp.get("proxies"), list):
                    return None
                filtered_grp = [p for p in grp["proxies"] if str(p) not in removed_names]
                if filtered_grp:
                    grp["proxies"] = filtered_grp
                    kept_groups.append(grp)
                elif grp.get("name"):
                    gname = str(grp["name"])
                    empty_groups.add(gname)
                    all_removed_groups.add(gname)
                else:
                    return None
            while empty_groups:
                newly_empty: set[str] = set()
                next_groups = []
                for grp in kept_groups:
                    if not isinstance(grp, dict) or not isinstance(grp.get("proxies"), list):
                        return None
                    filtered_grp = [p for p in grp["proxies"] if str(p) not in empty_groups]
                    if filtered_grp:
                        grp["proxies"] = filtered_grp
                        next_groups.append(grp)
                    elif grp.get("name"):
                        gname = str(grp["name"])
                        newly_empty.add(gname)
                        all_removed_groups.add(gname)
                    else:
                        return None
                kept_groups = next_groups
                empty_groups = newly_empty
            if doc["proxy-groups"] and not kept_groups:
                return None
            doc["proxy-groups"] = kept_groups

        valid_proxy_names = {
            str(item["name"]) for item in kept if isinstance(item, dict) and item.get("name")
        }
        valid_group_names = set()
        if isinstance(doc.get("proxy-groups"), list):
            for grp in doc["proxy-groups"]:
                if not isinstance(grp, dict) or not grp.get("name"):
                    return None
                valid_group_names.add(str(grp["name"]))

        valid_targets = builtin_targets | valid_proxy_names | valid_group_names
        if isinstance(doc.get("proxy-groups"), list):
            for grp in doc["proxy-groups"]:
                plist = grp.get("proxies")
                if not isinstance(plist, list) or not plist:
                    return None
                if any(str(member) not in valid_targets for member in plist):
                    return None

        invalid_targets = removed_names | all_removed_groups
        if invalid_targets and isinstance(doc.get("rules"), list):
            for rule in doc["rules"]:
                if not isinstance(rule, str):
                    continue
                parts = [p.strip() for p in rule.split(",")]
                if len(parts) >= 2:
                    policy = parts[-2] if parts[-1].lower() == "no-resolve" and len(parts) >= 3 else parts[-1]
                    if policy in invalid_targets or policy not in valid_targets:
                        return None

        return _waga_yaml.safe_dump(doc, allow_unicode=True, sort_keys=False)
    except ImportError:
        if "proxy-groups:" in text:
            return None
        lines = text.splitlines()
        out: list[str] = []
        in_proxies = False
        cur_item: list[str] = []
        cur_dead = False
        kept_count = 0
        removed_count = 0

        def flush_item() -> None:
            nonlocal kept_count, removed_count
            if not cur_item:
                return
            if cur_dead:
                removed_count += 1
            else:
                kept_count += 1
                out.extend(cur_item)

        for ln in lines:
            stripped = ln.strip()
            if re.match(r"^proxies\s*:", ln):
                in_proxies = True
                out.append(ln)
                continue
            if in_proxies and ln and not ln[0].isspace() and not stripped.startswith("-"):
                flush_item()
                cur_item = []
                cur_dead = False
                in_proxies = False
                out.append(ln)
                continue
            if in_proxies:
                if re.match(r"^\s*-\s+", ln):
                    flush_item()
                    cur_item = [ln]
                    cur_dead = False
                    m_srv = re.search(r'\bserver\s*:\s*["\x27]?([^"\x27,}\s]+)', ln)
                    if m_srv and m_srv.group(1).lower() in dead_hosts:
                        cur_dead = True
                else:
                    cur_item.append(ln)
                    m_srv = re.match(r'^\s*server\s*:\s*["\x27]?([^"\x27\s]+)', ln)
                    if m_srv and m_srv.group(1).lower() in dead_hosts:
                        cur_dead = True
            else:
                out.append(ln)
        if in_proxies:
            flush_item()
        if removed_count > 0 and kept_count > 0:
            return "\n".join(out) + "\n"
        return None
    except Exception:
        return None


def _waga_load_dead_hosts_set() -> set[str]:
    dead_path = _waga_os.environ.get("WAGA_DEAD_NODES_FILE", "/var/lib/waga/sentinel/dead_nodes.list")
    if not _waga_os.path.isfile(dead_path):
        return set()
    hosts: set[str] = set()
    try:
        with open(dead_path, "r", encoding="utf-8", errors="ignore") as f:
            for ln in f:
                ln = ln.strip()
                if not ln or ln.startswith("#"):
                    continue
                host = ln.split("|", 1)[0].strip().lower()
                if host:
                    hosts.add(host)
    except OSError:
        pass
    return hosts


def _waga_apply_dead_node_filter_inner(raw_body: bytes) -> bytes:
    """Фильтрует недоступные узлы из dead_nodes.list (URI, Base64 URI и Clash/Mihomo YAML)."""
    import base64 as _waga_b64

    if not raw_body:
        return raw_body
    try:
        text = raw_body.decode("utf-8")
    except UnicodeDecodeError:
        return raw_body

    stripped = text.strip()
    if not stripped:
        return raw_body

    dead_hosts = _waga_load_dead_hosts_set()

    # 1. Проверка Clash / Mihomo YAML
    if "proxies:" in text and "://" not in stripped.splitlines()[0]:
        yaml_filtered = _waga_filter_clash_yaml_nodes(text, dead_hosts)
        if yaml_filtered is not None:
            return yaml_filtered.encode("utf-8")

    # 2. Проверка Base64 или обычного URI-списка
    is_b64 = False
    if "://" not in stripped and "\n" not in stripped and "\r" not in stripped:
        try:
            padded = stripped + "=" * ((4 - len(stripped) % 4) % 4)
            decoded = _waga_b64.b64decode(padded, validate=True).decode("utf-8")
            if "://" in decoded:
                text = decoded
                is_b64 = True
            elif "proxies:" in decoded:
                yaml_filtered = _waga_filter_clash_yaml_nodes(decoded, dead_hosts)
                if yaml_filtered is not None:
                    return _waga_b64.b64encode(yaml_filtered.encode("utf-8"))
                return raw_body
        except Exception:
            return raw_body

    lines = [ln for ln in text.splitlines() if ln.strip()]
    if not lines:
        return raw_body

    filter_fn = globals().get("_waga_filter_dead_nodes")
    if callable(filter_fn):
        filtered = filter_fn(lines)
    elif dead_hosts:
        filtered = [ln for ln in lines if not any(h in ln.lower() for h in dead_hosts)]
    else:
        return raw_body

    if not filtered or filtered == lines:
        return raw_body

    out_text = "\n".join(filtered) + "\n"
    if is_b64:
        return _waga_b64.b64encode(out_text.encode("utf-8"))
    return out_text.encode("utf-8")

class _WagaBoundedThreadingHTTPServer(_WagaThreadingHTTPServer):
    """ThreadingHTTPServer с ограниченным пулом рабочих потоков и защитой от DoS."""
    daemon_threads = True
    request_queue_size = 64

    def __init__(self, server_address, RequestHandlerClass, max_workers: int | None = None):
        super().__init__(server_address, RequestHandlerClass)
        workers = max_workers or max(4, int(_waga_os.environ.get("WAGA_MAX_HTTP_WORKERS", str(WAGA_MAX_CONCURRENT * 2))))
        self._executor = _waga_cf.ThreadPoolExecutor(max_workers=workers, thread_name_prefix="waga-http")
        self._conn_sem = _waga_thr.BoundedSemaphore(max(8, workers * 3))

    def process_request(self, request, client_address):
        if not self._conn_sem.acquire(blocking=False):
            try:
                request.sendall(
                    b"HTTP/1.1 503 Service Unavailable\r\n"
                    b"Retry-After: 5\r\n"
                    b"Content-Length: 19\r\n"
                    b"Connection: close\r\n\r\n"
                    b"Service Unavailable"
                )
            except Exception:
                pass
            self.shutdown_request(request)
            return
        try:
            self._executor.submit(self._waga_run_request_guarded, request, client_address)
        except Exception:
            self._conn_sem.release()
            self.shutdown_request(request)

    def _waga_run_request_guarded(self, request, client_address):
        try:
            self.process_request_thread(request, client_address)
        finally:
            self._conn_sem.release()
    def server_close(self):
        try:
            super().server_close()
        finally:
            self._executor.shutdown(wait=False)


def upstream(sub_id, ua, host, accept, prefix, extra_hdrs=None, **kwargs):
    now = _waga_time.time()
    dmtime = _waga_dead_nodes_mtime()
    variant = _waga_request_variant_hash(host, accept, prefix, extra_hdrs)
    cache_key = (str(sub_id), str(ua or ""), variant, dmtime)

    with _WAGA_MEM_CACHE_LOCK:
        expired = [k for k, v in _WAGA_MEM_CACHE.items() if (now - v[0]) > _WAGA_MEM_CACHE_TTL or k[3] != dmtime]
        for k in expired:
            _WAGA_MEM_CACHE.pop(k, None)
        cached = _WAGA_MEM_CACHE.get(cache_key)
        if cached:
            _, c_status, c_hdrs, c_body, c_etag = cached
            hdrs_out = dict(c_hdrs)
            hdrs_out["etag"] = c_etag
            hdrs_out["x-cache"] = "HIT"
            return c_status, hdrs_out, c_body

    try:
        status, hdrs, body = _waga_upstream_raw(sub_id, ua, host, accept, prefix, extra_hdrs, **kwargs)
    except Exception:
        status, hdrs, body = 502, {}, b""

    if status == 200 and body:
        filtered_body = _waga_apply_dead_node_filter(body)
        etag = f'W/"{_waga_hashlib.sha256(filtered_body).hexdigest()[:16]}"'
        hdrs_out = dict(hdrs)
        hdrs_out["etag"] = etag
        hdrs_out["x-cache"] = "MISS"
        _waga_save_stale_snapshot(str(sub_id), str(ua or ""), hdrs_out, filtered_body, variant)
        with _WAGA_MEM_CACHE_LOCK:
            _WAGA_MEM_CACHE[cache_key] = (now, 200, hdrs_out, filtered_body, etag)
        return 200, hdrs_out, filtered_body

    if status in (502, 503, 504):
        stale = _waga_load_stale_snapshot(str(sub_id), str(ua or ""), variant)
        if stale is not None:
            s_hdrs, s_body = stale
            s_body = _waga_apply_dead_node_filter(s_body)
            s_hdrs["x-cache"] = "STALE"
            s_hdrs["etag"] = f'W/"{_waga_hashlib.sha256(s_body).hexdigest()[:16]}"'
            return 200, s_hdrs, s_body

    return status, hdrs, body


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "nginx"
    sys_version = ""
    protocol_version = "HTTP/1.1"  # как у nginx; ответы всегда с Content-Length
    timeout = 20  # зависшие соединения не держим

    def version_string(self):  # «Server: nginx» без хвостового пробела
        return self.server_version

    def setup(self):
        # TLS-рукопожатие – в потоке запроса, а не в общем цикле приёма соединений.
        # Без сертификата (за nginx, на 127.0.0.1) работаем по обычному HTTP.
        self.request.settimeout(self.timeout)
        if self.server.ssl_ctx is not None:
            self.request = self.server.ssl_ctx.wrap_socket(self.request, server_side=True)
        super().setup()

    def handle(self):
        try:
            super().handle()
        except (ssl.SSLError, ConnectionError, socket.timeout, OSError):
            pass

    def log_message(self, fmt, *args):  # без IP клиентов в логах
        pass

    def send_connection(self):
        # nginx на ответ с keep-alive пишет «Connection: keep-alive», перед закрытием – «Connection: close».
        self.send_header("Connection", "close" if self.close_connection else "keep-alive")

    def send_plain(self, code, text=""):
        body = text.encode()
        inm = self.headers.get("If-None-Match", "").strip()
        resp_etag = hdrs.get("etag", "") if "hdrs" in locals() and isinstance(hdrs, dict) else ""
        if code == 200 and inm and resp_etag and inm == resp_etag:
            self.send_response(304)
            self.send_header("ETag", resp_etag)
            self.send_header("X-Cache", hdrs.get("x-cache", "HIT"))
            self.end_headers()
            return
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_connection()
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def send_error(self, code, message=None, explain=None):
        # Свои ответы вместо страницы ошибок Python, в том же виде, что у обычного nginx.
        # На мусорную строку запроса Python считает запрос HTTP/0.9 и пишет одно тело, без строки статуса;
        # nginx отвечает «HTTP/1.1 400 Bad Request» с заголовками.
        self.request_version = "HTTP/1.1"
        self.close_connection = True
        self.send_html_error(code)

    def send_html_error(self, code):
        phrase = self.responses.get(code, ("Error",))[0]
        body = (f"<html>\r\n<head><title>{code} {phrase}</title></head>\r\n<body>\r\n<center><h1>{code} {phrase}</h1></center>\r\n"
                "<hr><center>nginx</center>\r\n</body>\r\n</html>\r\n").encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.send_connection()
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_other(self):
        # Тело запроса не читаем – значит, и соединение дальше не держим.
        self.close_connection = True
        self.send_html_error(404)

    do_POST = do_PUT = do_DELETE = do_PATCH = do_OPTIONS = do_other

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        prefix = next((x for x in (PATH, *EXTRA) if path.startswith(x)), None)
        if prefix is None:
            return self.send_html_error(404)
        sub_id = path[len(prefix):]
        if not SUB_ID.match(sub_id) and not (prefix == PATH and ASSET.match(sub_id)):
            return self.send_html_error(404)
        ua = self.headers.get("User-Agent", "")
        host = CONF.get("link_host") or self.headers.get("Host", CONF.get("host", ""))
        accept = self.headers.get("Accept", "")
        extra_hdrs = {k: v for k, v in self.headers.items() if k.lower().startswith(("x-hwid", "x-device-", "x-ver-"))}
        code, headers, body = upstream(sub_id, upstream_ua(ua), host, accept, prefix, extra_hdrs)
        if code is None:
            return self.send_html_error(502)

        clash = (bool(CLASH_UA.search(ua)) or prefix != PATH) and "yaml" in headers.get("content-type", "")
        awg = clash and not NO_AWG_UA.search(ua)
        # В журнал – только приложение и что ему отдали, без IP.
        log(f"{ua[:80]!r} → {'clash+awg' if awg else 'clash' if clash else headers.get('content-type', '?').split(';')[0]}")
        try:
            if code == 200 and clash and not awg:
                body = strip_awg(body)
            elif code == 200 and awg and not sub_id.endswith(("-awg", "-tg")):
                # Подмешиваем дополнительную подписку «<id>-awg» для второго профиля AmneziaWG.
                acode, _, abody = upstream(sub_id + "-awg", ua, host, accept, prefix, extra_hdrs, max_bytes=WAGA_MAX_AWG_BYTES)
                if acode == 200 and abody:
                    abody = _waga_apply_dead_node_filter(abody)
                if acode == 200 and abody:
                    body = merge_awg(body, abody)
            elif code == 200 and ("json" in headers.get("content-type", "") or (
                    "text/plain" in headers.get("content-type", "") and body.lstrip()[:1] in (b"[", b"{"))):
                # Панель 3.9 отдаёт JSON-подписку с Content-Type text/plain – определяем по телу.
                body = fix_vless_encryption(body, load_grace())
            elif code == 200 and "text/plain" in headers.get("content-type", ""):
                body = strip_links(body, load_grace())
            if code == 200 and clash and CONF.get("auto", True):
                body = add_auto(body)
            if code == 200 and clash and CONF.get("dns", True):
                body = add_dns(body)
            if code == 200 and awg:
                # Правила – только приложениям на ядре Mihomo (проверено: geosite, sniffer, nameserver-policy). Karing, Hiddify
                # и другие на sing-box тоже могут просить формат Clash, но свою маршрутизацию они ведут сами: им подписка прежняя.
                loaded = load_rules()
                if loaded:
                    body = apply_rules(body, loaded)
        except (yaml.YAMLError, UnicodeError) as e:
            log(f"не удалось обработать подписку: {e}")

        self.send_response(code)
        for k in PASS_HEADERS:
            if k in headers:
                v = fix_userinfo(headers[k]) if k == "subscription-userinfo" else headers[k]
                if v and "\r" not in v and "\n" not in v:
                    self.send_header(k.title(), v)
        if code == 200 and "announce" not in headers:
            ann = read_opt(ANNOUNCE_FILE, 2048)
            if ann:
                self.send_header("Announce", "base64:" + base64.b64encode(ann.encode("utf-8")).decode("ascii"))
        if code == 200 and "routing" not in headers:
            rt = load_happ_routing()
            if rt and "\r" not in rt and "\n" not in rt:
                self.send_header("Routing", rt)
                if "routing-enable" not in headers:
                    self.send_header("Routing-Enable", "1")
        self.send_header("Content-Length", str(len(body)))
        self.send_connection()
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


def _waga_apply_dead_node_filter(payload: bytes) -> bytes:
    # WAGA_ALL_NODES_DEAD_FALLBACK_V166: никогда не отдаём пустую подписку, если упали все узлы
    filtered = _waga_apply_dead_node_filter_inner(payload)
    if not filtered or not filtered.strip():
        return payload
    try:
        txt = filtered.decode("utf-8", errors="ignore").strip()
        if "proxies:" in txt:
            has_proxy = any(ln.lstrip().startswith("- name:") or ln.lstrip().startswith("- {") for ln in txt.splitlines())
            if not has_proxy:
                return payload
    except Exception:
        pass
    return filtered


if __name__ == "__main__":
    class Server(_WagaBoundedThreadingHTTPServer):
        def __init__(self, server_address, RequestHandlerClass):
            _raw_w = os.environ.get('WAGA_SUB_MAX_WORKERS') or os.environ.get('WAGA_MAX_HTTP_WORKERS') or '8'
            _w = max(2, int(_raw_w))
            super().__init__(server_address, RequestHandlerClass, max_workers=_w)
        daemon_threads = True
        ssl_ctx = None

        def handle_error(self, request, client_address):  # обрывы TLS от сканеров – не ошибка
            import sys as _sys
            exc = _sys.exc_info()[1]
            if exc is not None and not isinstance(exc, (ssl.SSLError, ConnectionError, socket.timeout, OSError)):
                log(f"handler error: {type(exc).__name__}: {exc}")
        address_family = socket.AF_INET6 if ":" in CONF.get("listen", "") else socket.AF_INET


    def routing_payload(kind, loaded):
        """Профиль маршрутизации для самой панели 3X-UI (она раздаёт его приложениям на Xray): kind = happ | json.
        happ – заголовок Routing для Happ: через VPN только список, GlobalProxy=false.
        json – правила для JSON-подписки Xray (серверы DoH 1.1.1.1 и 8.8.8.8 – тоже через VPN); конструктор панели всегда ставит в конец «всё через прокси», поэтому остальное
        отправляем напрямую раньше (порядок block-proxy-direct, прямые regexp:.* и 0.0.0.0/0)."""
        rules, direct_dns = loaded
        sites, ips = [], []
        for k, v in rules:
            if k == "GEOSITE":
                sites.append("geosite:" + v)
            elif k == "DOMAIN-SUFFIX":
                sites.append("domain:" + v)
            elif k == "DOMAIN":
                sites.append("full:" + v)
            elif k == "DOMAIN-KEYWORD":
                sites.append(v)
            elif k == "GEOIP":
                ips.append("geoip:" + v)
            else:
                ips.append(v)
        if kind == "happ":
            data = {"Name": "Дядя Вова VPN", "GlobalProxy": "false", "DomainStrategy": "IPIfNonMatch", "ProxySites": sites,
                    "ProxyIp": ips, "DirectIp": ["geoip:private"]}
        else:
            # localhost – системный DNS клиента для прямых сайтов (как в подписке Mihomo); список direct_dns его заменяет.
            data = {"Name": "Дядя Вова VPN", "DomainStrategy": "IPIfNonMatch", "RouteOrder": "block-proxy-direct",
                    "ProxySites": sites, "ProxyIp": ["1.1.1.1", "8.8.8.8"] + ips, "DirectSites": ["regexp:.*"],
                    "DirectIp": ["geoip:private", "0.0.0.0/0", "::/0"], "DomesticDNSDomain": direct_dns[0] if direct_dns else "localhost"}
        text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        # Happ ждёт в заголовке ссылку happ://routing/onadd/<base64>; панели для JSON-подписки нужен обычный JSON.
        return "happ://routing/onadd/" + base64.b64encode(text.encode()).decode() if kind == "happ" else text


    GEO_URL = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/{}.dat"


    def unknown_geo(kind, names):
        """Сверяет категории GEOSITE/GEOIP с базой, которую скачают приложения: неизвестное имя ломает запуск конфига у клиента.
        Нет доступа к GitHub – не проверяем."""
        if not names:
            return []
        try:
            data = _waga_fetch_geo_asset(kind, GEO_URL.format(kind), timeout=30)
            if not data:
                raise OSError("Geo asset unavailable")
        except (urllib.error.URLError, OSError) as e:
            print(f"Категории {kind.upper()} не проверил: база недоступна ({e}). Названия сверьте по github.com/MetaCubeX/meta-rules-dat.")
            return []
        return [n for n in names if b"\x0a" + bytes([len(n)]) + n.upper().encode() not in data]


    def main():
        if "--routing-payload" in sys.argv:
            # waga net split: профиль для панели (для Happ и Xray); пусто и код 1, если правил нет.
            loaded = load_rules(report=lambda m: print(m, file=sys.stderr))
            if not loaded:
                raise SystemExit(1)
            print(routing_payload(sys.argv[sys.argv.index("--routing-payload") + 1], loaded))
            raise SystemExit(0)
        if "--check-rules" in sys.argv:
            # waga net split check: тот же разбор, что и при выдаче подписки, но с отчётом на экран.
            loaded = load_rules(report=print)
            if loaded:
                print(f"Правил через VPN: {len(loaded[0])}; DNS для остального: {', '.join(loaded[1]) or 'системный'}")
                bad = [f"{k} {n}" for k in ("geosite", "geoip") for n in unknown_geo(k, [v for kk, v in loaded[0] if kk == k.upper()])]
                if bad:
                    print("Нет такой категории: " + ", ".join(bad) + ". Приложение не сможет запустить конфиг – исправьте или удалите эти строки.")
                    raise SystemExit(2)
            raise SystemExit(0 if loaded else 1)
        cert, key = CONF.get("cert"), CONF.get("key")
        if cert and CREDS and os.path.exists(os.path.join(CREDS, "cert.pem")):
            cert, key = os.path.join(CREDS, "cert.pem"), os.path.join(CREDS, "key.pem")
        if not cert:
            srv = Server((CONF.get("listen", "127.0.0.1"), int(CONF["port"])), Handler)
            log(f"waga-sub слушает {CONF.get('listen', '127.0.0.1')}:{CONF['port']} (TLS снимает nginx)")  # путь подписки в журнал не пишем: он секретный
            srv.serve_forever()
            return
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.set_alpn_protocols(["http/1.1"])  # как nginx без http2: клиент предложил http/1.1 – соглашаемся
        ctx.load_cert_chain(cert, key)
        stamp = [os.path.getmtime(cert)]

        def reload_cert():
            # Let's Encrypt на IP живёт 6 дней – после продления берём новый сертификат без перезапуска.
            while True:
                time.sleep(600)
                try:
                    m = os.path.getmtime(cert)
                    if m != stamp[0]:
                        ctx.load_cert_chain(cert, key)
                        stamp[0] = m
                        log("сертификат обновлён")
                except (OSError, ssl.SSLError) as e:
                    log(f"не удалось перечитать сертификат: {e}")

        threading.Thread(target=reload_cert, daemon=True).start()
        srv = Server((CONF.get("listen", "0.0.0.0"), int(CONF["port"])), Handler)
        srv.ssl_ctx = ctx
        log(f"waga-sub слушает {CONF.get('listen', '0.0.0.0')}:{CONF['port']}")
        srv.serve_forever()


    if __name__ == "__main__":
        main()
