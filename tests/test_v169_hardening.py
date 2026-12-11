import hashlib
import os
import shutil
import sqlite3
import sys
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]


def _bash_exe() -> str:
    bash = shutil.which("bash")
    if bash and "System32" not in bash:
        return bash
    git = shutil.which("git")
    if git:
        git_root = Path(git).resolve().parents[1]
        for cand in (git_root / "bin" / "bash.exe", git_root / "usr" / "bin" / "bash.exe"):
            if cand.exists():
                return str(cand)
    return "bash"


def _to_posix(p: Path) -> str:
    s = str(p)
    if len(s) >= 2 and s[1] == ":":
        return "/" + s[0].lower() + s[2:].replace("\\", "/")
    return s.replace("\\", "/")


def _run_bash(script: str, env: dict | None = None) -> subprocess.CompletedProcess:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    return subprocess.run(
        [_bash_exe(), "-s"],
        input=script,
        cwd=str(ROOT),
        env=merged_env,
        capture_output=True,
        text=True,
    )


def test_0037_atomic_deploy_all_9_assets_and_rollback(tmp_path: Path):
    stage = tmp_path / "stage"
    prefix = tmp_path / "rootfs"
    for sub in ("scripts", "tools", "data"):
        (stage / sub).mkdir(parents=True)

    rel_files = [
        "VERSION",
        "scripts/waga.sh",
        "scripts/waga-install.sh",
        "scripts/waga-sub.py",
        "tools/backup_crypto.py",
        "tools/core-compat.sh",
        "tools/waga_bot.py",
        "data/domains.json",
        "data/routing.json",
    ]
    for rel in rel_files:
        shutil.copy2(ROOT / rel, stage / rel)

    old_bot = prefix / "usr/local/share/waga/tools/waga_bot.py"
    old_bot.parent.mkdir(parents=True)
    old_bot.write_text("# old version 1.6.7\n", encoding="utf-8")

    st_p = _to_posix(stage)
    pr_p = _to_posix(prefix)
    res = _run_bash(
        f'source scripts/waga.sh --source-only && _waga_deploy_verified_assets "{st_p}" "{pr_p}"'
    )
    assert res.returncode == 0, f"deploy failed: {res.stderr}"

    expected_targets = [
        "usr/local/bin/waga",
        "usr/local/bin/waga-install",
        "usr/local/lib/waga-sub/waga_sub.py",
        "usr/local/bin/waga-sub.py",
        "usr/local/share/waga/tools/backup_crypto.py",
        "usr/local/share/waga/tools/core-compat.sh",
        "usr/local/share/waga/tools/waga_bot.py",
        "usr/local/share/waga/data/domains.json",
        "usr/local/share/waga/routing.json",
        "etc/waga/VERSION",
    ]
    for rel in expected_targets:
        assert (prefix / rel).is_file(), f"Missing deployed file: {rel}"

    assert hashlib.sha256(old_bot.read_bytes()).hexdigest() == hashlib.sha256(
        (ROOT / "tools/waga_bot.py").read_bytes()
    ).hexdigest()

    old_bot.write_text("# sentinel-before-failed-deploy\n", encoding="utf-8")
    (stage / "VERSION").write_text("9.9.9\n", encoding="utf-8")
    res_fail = _run_bash(
        f'source scripts/waga.sh --source-only && _waga_deploy_verified_assets "{st_p}" "{pr_p}"'
    )
    assert res_fail.returncode != 0
    assert old_bot.read_text(encoding="utf-8") == "# sentinel-before-failed-deploy\n"


def test_0037_authenticated_key_rotation(tmp_path: Path):
    if not shutil.which("ssh-keygen"):
        pytest.skip("ssh-keygen not available")

    old_key = tmp_path / "old_ed25519"
    new_key = tmp_path / "new_ed25519"
    rogue_key = tmp_path / "rogue_ed25519"
    for k in (old_key, new_key, rogue_key):
        subprocess.run(["ssh-keygen", "-t", "ed25519", "-N", "", "-f", str(k)], check=True, capture_output=True)

    old_pub = old_key.with_suffix(".pub").read_text(encoding="utf-8").split()[1]
    new_pub = new_key.with_suffix(".pub").read_text(encoding="utf-8").split()[1]

    cur_signers = tmp_path / "allowed_signers"
    next_signers = tmp_path / "allowed_signers.next"
    forged_sig = tmp_path / "forged.sig"
    valid_sig = tmp_path / "valid.sig"

    cur_signers.write_text(f"waga-release@3x-ui-waga ssh-ed25519 {old_pub}\n", encoding="utf-8")
    next_signers.write_text(f"waga-release@3x-ui-waga ssh-ed25519 {new_pub}\n", encoding="utf-8")

    subprocess.run(
        ["ssh-keygen", "-Y", "sign", "-f", str(rogue_key), "-n", "waga-key-rotation", str(next_signers)],
        check=True,
        capture_output=True,
    )
    shutil.move(str(next_signers) + ".sig", forged_sig)

    res_bad = _run_bash(
        f'source scripts/modules/supply_chain.sh && waga_migrate_allowed_signers "{_to_posix(cur_signers)}" "{_to_posix(next_signers)}" "{_to_posix(forged_sig)}" "{_to_posix(cur_signers)}"'
    )
    assert res_bad.returncode != 0
    assert old_pub in cur_signers.read_text(encoding="utf-8")
    assert new_pub not in cur_signers.read_text(encoding="utf-8")

    subprocess.run(
        ["ssh-keygen", "-Y", "sign", "-f", str(old_key), "-n", "waga-key-rotation", str(next_signers)],
        check=True,
        capture_output=True,
    )
    shutil.move(str(next_signers) + ".sig", valid_sig)

    res_ok = _run_bash(
        f'source scripts/modules/supply_chain.sh && waga_migrate_allowed_signers "{_to_posix(cur_signers)}" "{_to_posix(next_signers)}" "{_to_posix(valid_sig)}" "{_to_posix(cur_signers)}"'
    )
    assert res_ok.returncode == 0, res_ok.stderr
    assert new_pub in cur_signers.read_text(encoding="utf-8")


def test_0038_bot_offset_isolation_and_error_logging(tmp_path: Path, monkeypatch, capsys):
    import importlib.util

    spec = importlib.util.spec_from_file_location("waga_bot", str(ROOT / "tools/waga_bot.py"))
    bot = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bot)

    assert "/var/lib/waga-bot/bot_offset" in str(bot.OFFSET_PATH).replace("\\", "/")

    test_offset_file = tmp_path / "waga-bot" / "bot_offset"
    monkeypatch.setattr(bot, "OFFSET_PATH", test_offset_file)
    assert bot.save_offset(4242) is True
    assert bot.load_offset() == 4242

    blocker = tmp_path / "not_a_dir"
    blocker.write_text("x", encoding="utf-8")
    monkeypatch.setattr(bot, "OFFSET_PATH", blocker / "bot_offset")
    assert bot.save_offset(9999) is False
    err = capsys.readouterr().err
    assert "failed to persist offset" in err


def test_0039_sentinel_udp_unknown_not_marked_dead(tmp_path: Path):
    state_dir = tmp_path / "sentinel"
    nodes_conf = tmp_path / "sub-nodes.conf"
    nodes_conf.write_text(
        "hy2.example.com|443|hysteria2|primary\n"
        "awg.example.com|51821|amneziawg|primary\n"
        "quic.example.com|8443|quic|primary\n"
        "dead-tcp.example.invalid|443|tcp|primary\n"
        "opt-tcp.example.invalid|443|tcp|optional\n",
        encoding="utf-8",
    )

    res = _run_bash(
        f'export WAGA_SENTINEL_STATE_DIR="{_to_posix(state_dir)}" WAGA_SUB_NODES_CONF="{_to_posix(nodes_conf)}"; '
        'source scripts/lib/sentinel.sh && _waga_sentinel_update_sub_nodes'
    )
    assert res.returncode == 0, res.stderr

    dead_nodes = (state_dir / "dead_nodes.list").read_text(encoding="utf-8").splitlines()
    opt_nodes = (state_dir / "dead_optional_nodes.list").read_text(encoding="utf-8").splitlines()
    unk_nodes = (state_dir / "unknown_nodes.list").read_text(encoding="utf-8").splitlines()

    assert "dead-tcp.example.invalid" in dead_nodes
    assert "hy2.example.com" not in dead_nodes
    assert "awg.example.com" not in dead_nodes
    assert "quic.example.com" not in dead_nodes
    assert "opt-tcp.example.invalid" in opt_nodes
    assert any("hy2.example.com|443|hysteria2|UNKNOWN" in ln for ln in unk_nodes)
    assert any("awg.example.com|51821|amneziawg|UNKNOWN" in ln for ln in unk_nodes)


def test_0040_backup_cli_token_blocked_and_sqlite_python_fallback(tmp_path: Path):
    res_cli = _run_bash(
        'source scripts/waga.sh --source-only && sec_tg_backup on 123456:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghi 12345'
    )
    assert res_cli.returncode != 0
    assert "shell history" in (res_cli.stderr + res_cli.stdout)

    import tarfile

    key_file = tmp_path / "backup.key"
    key_file.write_text("super-secret-backup-key-1234567890\n", encoding="utf-8")

    db_path = tmp_path / "x-ui.db"
    conn = sqlite3.connect(str(db_path))
    conn.execute("CREATE TABLE test (id INTEGER PRIMARY KEY, val TEXT)")
    conn.execute("INSERT INTO test (val) VALUES ('ok')")
    conn.commit()
    conn.close()

    raw_tar = tmp_path / "raw.tar.gz"
    with tarfile.open(raw_tar, "w:gz") as tf:
        tf.add(db_path, arcname="x-ui.db")

    enc_gcm = tmp_path / "backup.tar.gz.gcm"
    subprocess.run(
        [sys.executable, str(ROOT / "tools/backup_crypto.py"), "encrypt", "-i", str(raw_tar), "-o", str(enc_gcm), "-k", str(key_file)],
        check=True,
    )

    no_sqlite_bin = tmp_path / "empty_bin"
    no_sqlite_bin.mkdir()
    py_dir = str(Path(shutil.which("python") or shutil.which("python3")).parent)
    minimal_path = f"{_to_posix(no_sqlite_bin)}:{_to_posix(Path(py_dir))}:/usr/bin:/bin"

    waga_sh_txt = (ROOT / "scripts/waga.sh").read_text(encoding="utf-8").replace(
        "/etc/waga/backup.key", _to_posix(key_file)
    ).replace(
        "/usr/local/share/waga/tools/backup_crypto.py", _to_posix(ROOT / "tools/backup_crypto.py")
    )
    custom_waga = tmp_path / "waga_test.sh"
    custom_waga.write_text(waga_sh_txt, encoding="utf-8", newline="\n")

    res_ok = _run_bash(
        f'PATH="{minimal_path}" bash -c \'source "{_to_posix(custom_waga)}" --source-only && _waga_tg_backup_verify "{_to_posix(enc_gcm)}"\''
    )
    assert res_ok.returncode == 0, res_ok.stderr

    bad_db = tmp_path / "bad" / "x-ui.db"
    bad_db.parent.mkdir()
    bad_db.write_bytes(b"corrupted sqlite header bytes 0000000000000000")
    bad_tar = tmp_path / "bad.tar.gz"
    with tarfile.open(bad_tar, "w:gz") as tf:
        tf.add(bad_db, arcname="x-ui.db")
    bad_gcm = tmp_path / "bad.tar.gz.gcm"
    subprocess.run(
        [sys.executable, str(ROOT / "tools/backup_crypto.py"), "encrypt", "-i", str(bad_tar), "-o", str(bad_gcm), "-k", str(key_file)],
        check=True,
    )
    res_bad = _run_bash(
        f'PATH="{minimal_path}" bash -c \'source "{_to_posix(custom_waga)}" --source-only && _waga_tg_backup_verify "{_to_posix(bad_gcm)}"\''
    )
    assert res_bad.returncode != 0


def test_0040_yaml_proxy_group_and_rule_integrity():
    import importlib.util

    yaml = pytest.importorskip("yaml")
    spec = importlib.util.spec_from_file_location("waga_sub", str(ROOT / "scripts/waga-sub.py"))
    sub = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(sub)

    yaml_valid = """proxies:
  - name: Node-Dead
    type: vless
    server: dead.example.com
    port: 443
  - name: Node-Alive
    type: vless
    server: alive.example.com
    port: 443
proxy-groups:
  - name: Auto-DeadOnly
    type: url-test
    proxies:
      - Node-Dead
  - name: Main-Select
    type: select
    proxies:
      - Auto-DeadOnly
      - Node-Alive
rules:
  - MATCH,Main-Select
"""
    filtered = sub._waga_filter_clash_yaml_nodes(yaml_valid, {"dead.example.com"})
    assert filtered is not None
    parsed = yaml.safe_load(filtered)
    assert [p["name"] for p in parsed["proxies"]] == ["Node-Alive"]
    assert [g["name"] for g in parsed["proxy-groups"]] == ["Main-Select"]
    assert parsed["proxy-groups"][0]["proxies"] == ["Node-Alive"]

    yaml_dangling_rule = """proxies:
  - name: Node-Dead
    type: vless
    server: dead.example.com
    port: 443
  - name: Node-Alive
    type: vless
    server: alive.example.com
    port: 443
proxy-groups:
  - name: Fallback-DeadOnly
    type: fallback
    proxies:
      - Node-Dead
  - name: Main-Select
    type: select
    proxies:
      - Node-Alive
rules:
  - DOMAIN-SUFFIX,example.org,Fallback-DeadOnly
  - MATCH,Main-Select
"""
    assert sub._waga_filter_clash_yaml_nodes(yaml_dangling_rule, {"dead.example.com"}) is None


def test_0041_waga_sub_helpers_defined_before_main_guard():
    src = (ROOT / "scripts" / "waga-sub.py").read_text(encoding="utf-8")
    idx_main = src.index('if __name__ == "__main__":')
    idx_fn = src.index("def _waga_apply_dead_node_filter(")
    assert idx_fn < idx_main, "_waga_apply_dead_node_filter must be defined before __main__ guard"
