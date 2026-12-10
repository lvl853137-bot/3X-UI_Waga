#!/usr/bin/env python3
"""WAGA Two-Way Telegram Command Bot (v1.6.9 hardened)."""
import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

DEAD_NODES_PATH = Path(os.environ.get("WAGA_DEAD_NODES_FILE", "/var/lib/waga/sentinel/dead_nodes.list"))
OFFSET_PATH = Path(os.environ.get("WAGA_BOT_OFFSET_FILE", "/var/lib/waga-bot/bot_offset"))
HELPER_BIN = os.environ.get("WAGA_BOT_HELPER", "/usr/local/libexec/waga-bot-helper")


def load_offset() -> int:
    try:
        if OFFSET_PATH.exists():
            raw = OFFSET_PATH.read_text(encoding="utf-8", errors="ignore").strip()
            if raw.isdigit():
                return int(raw)
    except Exception:
        pass
    return 0


def save_offset(offset: int) -> bool:
    tmp = OFFSET_PATH.with_name(f".{OFFSET_PATH.name}.tmp.{os.getpid()}")
    try:
        OFFSET_PATH.parent.mkdir(parents=True, exist_ok=True)
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(f"{int(offset)}\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, OFFSET_PATH)
        return True
    except Exception as exc:
        try:
            if tmp.exists():
                tmp.unlink()
        except Exception:
            pass
        print(f"[waga-bot] ERROR: failed to persist offset to {OFFSET_PATH}: {exc}", file=sys.stderr, flush=True)
        return False


def load_tg_config():
    env_file = Path(os.environ.get("WAGA_TG_ENV_FILE", "/etc/waga/tg.env"))
    cfg = {}
    if env_file.exists():
        for raw in env_file.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip()
            if (v.startswith('"') and v.endswith('"')) or (v.startswith("'") and v.endswith("'")):
                v = v[1:-1]
            cfg[k] = v

    token = os.environ.get("TG_BOT_TOKEN") or cfg.get("TG_BOT_TOKEN") or cfg.get("TELEGRAM_BOT_TOKEN", "")
    chat_id = os.environ.get("TG_CHAT_ID") or cfg.get("TG_CHAT_ID") or cfg.get("TELEGRAM_CHAT_ID", "")
    raw_users = os.environ.get("TG_ALLOWED_USER_IDS") or cfg.get("TG_ALLOWED_USER_IDS") or cfg.get("WAGA_TG_ADMIN_IDS", "")
    allowed_users = {u.strip() for u in raw_users.split(",") if u.strip()}
    if not allowed_users and chat_id and not chat_id.startswith("-"):
        allowed_users.add(chat_id.strip())
    return token.strip(), chat_id.strip(), allowed_users


def tg_api(token: str, method: str, payload: dict) -> dict:
    url = f"https://api.telegram.org/bot{token}/{method}"
    data = urllib.parse.urlencode(payload).encode("utf-8")
    req = urllib.request.Request(url, data=data, method="POST")
    with urllib.request.urlopen(req, timeout=35) as resp:
        return json.loads(resp.read().decode("utf-8", errors="replace"))


def is_authorized_message(token: str, expected_chat_id: str, allowed_users: set, msg: dict) -> bool:
    chat = msg.get("chat") or {}
    sender = msg.get("from") or {}
    chat_id = str(chat.get("id", ""))
    user_id = str(sender.get("id", ""))
    chat_type = str(chat.get("type", ""))

    if not chat_id or chat_id != str(expected_chat_id):
        return False
    if not user_id or user_id not in allowed_users:
        return False
    if chat_type in ("group", "supergroup"):
        try:
            res = tg_api(token, "getChatMember", {"chat_id": chat_id, "user_id": user_id})
            status = (res.get("result") or {}).get("status", "")
            if status not in ("creator", "administrator"):
                return False
        except Exception:
            return False
    return True


def _svc_state(svc: str) -> str:
    r = subprocess.run(["systemctl", "is-active", svc], capture_output=True, text=True)
    return r.stdout.strip() or "inactive"


def _run_privileged(action: str, timeout: int = 60) -> subprocess.CompletedProcess:
    if hasattr(os, "geteuid") and os.geteuid() != 0 and Path(HELPER_BIN).exists():
        return subprocess.run(["sudo", "-n", HELPER_BIN, action], capture_output=True, text=True, timeout=timeout)
    if action == "restart-xui":
        return subprocess.run(["systemctl", "restart", "x-ui"], capture_output=True, text=True, timeout=timeout)
    if action == "restart-waga-sub":
        return subprocess.run(["systemctl", "restart", "waga-sub"], capture_output=True, text=True, timeout=timeout)
    if action == "tg-backup":
        return subprocess.run(["/usr/local/bin/waga", "--tg-backup"], capture_output=True, text=True, timeout=timeout)
    raise ValueError(f"Unsupported action: {action}")


def handle_command(cmd: str) -> str:
    c = cmd.split()[0].split("@")[0].lower()
    if c == "/status":
        xui = _svc_state("x-ui")
        sub = _svc_state("waga-sub")
        sent = _svc_state("waga-sentinel.timer")
        return f"WAGA Status:\n- x-ui: {xui}\n- waga-sub: {sub}\n- sentinel.timer: {sent}"
    if c == "/nodes":
        if not DEAD_NODES_PATH.exists():
            return "Все узлы активны (dead_nodes.list пуст)."
        dead = [ln.strip() for ln in DEAD_NODES_PATH.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip() and not ln.startswith("#")]
        if not dead:
            return "Все узлы активны (0 недоступных)."
        return "Недоступные узлы:\n" + "\n".join(f"- {d}" for d in dead)
    if c == "/restart":
        errors = []
        r1 = _run_privileged("restart-xui", timeout=45)
        if r1.returncode != 0:
            errors.append(f"x-ui rc={r1.returncode}: {(r1.stderr or r1.stdout).strip()}")
        if _svc_state("waga-sub") == "active":
            r2 = _run_privileged("restart-waga-sub", timeout=45)
            if r2.returncode != 0:
                errors.append(f"waga-sub rc={r2.returncode}: {(r2.stderr or r2.stdout).strip()}")
        xui = _svc_state("x-ui")
        sub = _svc_state("waga-sub")
        if errors:
            return "Ошибка перезапуска:\n" + "\n".join(f"- {e}" for e in errors) + f"\nСостояние: x-ui={xui}, waga-sub={sub}"
        return f"Перезапуск выполнен:\n- x-ui: {xui}\n- waga-sub: {sub}"
    if c == "/backup":
        r = _run_privileged("tg-backup", timeout=120)
        return r.stdout.strip() or r.stderr.strip() or ("Бэкап отправлен." if r.returncode == 0 else "Ошибка бэкапа.")
    return "Доступные команды: /status, /nodes, /restart, /backup"


def main():
    token, chat_id, allowed_users = load_tg_config()
    if not token or not chat_id:
        raise SystemExit("TG_BOT_TOKEN / TG_CHAT_ID not configured")
    offset = load_offset()
    while True:
        try:
            updates = tg_api(token, "getUpdates", {"timeout": 25, "offset": offset})
            for upd in updates.get("result", []):
                upd_id = int(upd.get("update_id", 0))
                if upd_id + 1 > offset:
                    offset = upd_id + 1
                    save_offset(offset)
                msg = upd.get("message") or {}
                text = (msg.get("text") or "").strip()
                if not text.startswith("/"):
                    continue
                if not is_authorized_message(token, chat_id, allowed_users, msg):
                    continue
                reply = handle_command(text)
                tg_api(token, "sendMessage", {"chat_id": chat_id, "text": reply})
        except Exception:
            time.sleep(5)


if __name__ == "__main__":
    main()
