import json
import pathlib
import sqlite3
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]


def test_no_corrupted_sni_function_name():
    for sh in (ROOT / "scripts").rglob("*.sh"):
        text = sh.read_text(encoding="utf-8")
        assert "waga_fix_broken_reality_snì" not in text, f"Corrupted symbol in {sh}"


def test_sni_heal_replaces_dead_sni_for_reality_and_xhttp(tmp_path):
    db = tmp_path / "x-ui.db"
    con = sqlite3.connect(db)
    con.execute("CREATE TABLE inbounds (id INTEGER PRIMARY KEY, remark TEXT, protocol TEXT, port INTEGER, enable INTEGER, settings TEXT, stream_settings TEXT)")
    dead_reality = json.dumps({
        "security": "reality",
        "realitySettings": {"dest": "captcha.sloh38.ru:443", "serverNames": ["captcha.sloh38.ru"]},
    })
    dead_xhttp = json.dumps({
        "security": "reality",
        "network": "xhttp",
        "realitySettings": {"dest": "captcha.sloh38.ru:443", "serverNames": ["captcha.sloh38.ru"]},
    })
    con.execute("INSERT INTO inbounds VALUES (1, '🇲🇰Македония', 'vless', 443, 1, '{}', ?)", (dead_reality,))
    con.execute("INSERT INTO inbounds VALUES (2, 'XHTTP', 'vless', 443, 1, '{}', ?)", (dead_xhttp,))
    con.commit()
    con.close()

    script = ROOT / "scripts" / "modules" / "sni_xhttp_heal.sh"
    res = subprocess.run(
        ["bash", "-c", f'source "{script}" && waga_fix_broken_reality_sni "{db}"'],
        capture_output=True,
        text=True,
        check=True,
    )
    assert "Исправлено Reality/XHTTP SNI: 2" in res.stdout

    con = sqlite3.connect(db)
    for (sraw,) in con.execute("SELECT stream_settings FROM inbounds").fetchall():
        st = json.loads(sraw)
        assert "captcha.sloh38.ru" not in st["realitySettings"]["dest"]
        assert "captcha.sloh38.ru" not in st["realitySettings"]["serverNames"]
    con.close()


def test_singbox_json_generation(tmp_path):
    db = tmp_path / "x-ui.db"
    con = sqlite3.connect(db)
    con.execute("CREATE TABLE inbounds (id INTEGER PRIMARY KEY, remark TEXT, protocol TEXT, port INTEGER, enable INTEGER, settings TEXT, stream_settings TEXT)")
    con.execute(
        "INSERT INTO inbounds VALUES (1, 'Main', 'vless', 443, 1, ?, ?)",
        (
            json.dumps({"clients": [{"id": "11111111-1111-1111-1111-111111111111"}]}),
            json.dumps({"security": "reality", "realitySettings": {"serverNames": ["www.microsoft.com"], "settings": {"publicKey": "PUB"}, "shortIds": ["abcd"]}}),
        ),
    )
    con.commit()
    con.close()

    script = ROOT / "scripts" / "modules" / "sub_extras.sh"
    res = subprocess.run(
        ["bash", "-c", f'source "{script}" && waga_generate_singbox_json "{db}" -'],
        capture_output=True,
        text=True,
        check=True,
    )
    parsed = json.loads(res.stdout)
    assert any(o.get("type") == "vless" for o in parsed["outbounds"])
