#!/usr/bin/env python3
"""WAGA Two-Way Telegram Command Bot (long polling, strict chat_id allowlist)."""
from __future__ import annotations

import json
import os
import subprocess
import time
import urllib.parse
import urllib.request
from pathlib import Path


def _unescape_env(val: str) -> str:
    return (
        val.replace("\\n", "\n")
        .replace("\\r", "\r")
        .replace('\\"', '"')
        .replace("\\$", "$")
        .replace("\\`", "`")
        .replace("\\\\", "\\")
    )


def load_tg_config() -> tuple[str, str]:
    token = os.environ.get("TG_BOT_TOKEN", "").strip()
    chat_id = os.environ.get("TG_CHAT_ID", "").strip()
    for candidate in (
        os.environ.get("WAGA_TG_ENV_FILE", ""),
        "/etc/waga/tg.env",
        "/etc/waga/waga.env",
    ):
        if not candidate or not os.path.isfile(candidate):
            continue
        with open(candidate, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                k, v = line.split("=", 1)
                k = k.strip()
                v = v.strip()
                if len(v) >= 2 and v[0] == '"' and v[-1] == '"':
                    v = _unescape_env(v[1:-1])
                elif len(v) >= 2 and v[0] == "'" and v[-1] == "'":
                    v = v[1:-1]
                if k in ("TG_BOT_TOKEN", "TELEGRAM_BOT_TOKEN") and not token:
                    token = v
                elif k in ("TG_CHAT_ID", "TELEGRAM_CHAT_ID") and not chat_id:
                    chat_id = v
    return token, chat_id


def tg_api(token: str, method: str, params: dict | None = None, timeout: int = 35) -> dict:
    url = f"https://api.telegram.org/bot{token}/{method}"
    data = urllib.parse.urlencode(params or {}).encode("utf-8") if params else None
    req = urllib.request.Request(url, data=data, method="POST" if data else "GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def send_reply(token: str, chat_id: str, text: str) -> None:
    try:
        tg_api(token, "sendMessage", {"chat_id": chat_id, "text": text[:4000]}, timeout=15)
    except Exception:
        pass


def handle_command(cmd: str) -> str:
    cmd = cmd.split()[0].split("@")[0].lower()
    if cmd == "/status":
        services = ["x-ui", "xray", "nginx", "waga-sub", "waga-sentinel.timer"]
        lines = ["WAGA VPS Status:"]
        for svc in services:
            res = subprocess.run(["systemctl", "is-active", svc], capture_output=True, text=True)
            lines.append(f"• {svc}: {res.stdout.strip() or 'inactive'}")
        try:
            with open("/proc/loadavg", "r", encoding="utf-8") as f:
                lines.append(f"• Loadavg: {' '.join(f.read().split()[:3])}")
        except OSError:
            pass
        return "\n".join(lines)

    if cmd == "/nodes":
        dead_file = Path("/etc/waga/dead_nodes.list")
        if not dead_file.exists():
            return "Недоступные узлы (dead_nodes.list): 0 (все узлы активны)."
        dead = [ln.strip() for ln in dead_file.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip() and not ln.startswith("#")]
        if not dead:
            return "Недоступные узлы (dead_nodes.list): 0 (все узлы активны)."
        return f"Исключённые узлы ({len(dead)}):\n" + "\n".join(f"• {d}" for d in dead[:30])

    if cmd == "/backup":
        res = subprocess.run(["/usr/local/bin/waga", "--tg-backup"], capture_output=True, text=True, timeout=90)
        if res.returncode == 0:
            return res.stdout.strip() or "Зашифрованный бэкап успешно создан и отправлен."
        return f"Ошибка бэкапа:\n{(res.stderr or res.stdout).strip()[:500]}"

    if cmd == "/restart":
        subprocess.run(["systemctl", "restart", "xray", "nginx"], capture_output=True, text=True, timeout=30)
        return "Службы xray и nginx перезапущены."

    return (
        "Доступные команды WAGA Bot:\n"
        "/status — статус служб и нагрузка сервера\n"
        "/nodes — список недоступных узлов (dead_nodes)\n"
        "/backup — создать и отправить зашифрованный бэкап\n"
        "/restart — перезапустить xray и nginx"
    )


def main() -> int:
    token, allowed_chat = load_tg_config()
    if not token or not allowed_chat:
        return 1

    offset = 0
    while True:
        try:
            updates = tg_api(token, "getUpdates", {"offset": offset, "timeout": 25}, timeout=35)
            for item in updates.get("result", []):
                offset = max(offset, int(item["update_id"]) + 1)
                msg = item.get("message") or {}
                chat = str((msg.get("chat") or {}).get("id", ""))
                text = (msg.get("text") or "").strip()
                if chat != allowed_chat or not text.startswith("/"):
                    continue
                reply = handle_command(text)
                send_reply(token, allowed_chat, reply)
        except Exception:
            time.sleep(5)


if __name__ == "__main__":
    raise SystemExit(main())
