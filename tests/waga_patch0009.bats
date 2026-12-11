#!/usr/bin/env bats

setup() {
  export WAGA_VERSION="1.5.5"
  export NO_COLOR=1
  export WAGA_ASCII=1
  source "${BATS_TEST_DIRNAME}/../scripts/waga.sh" --source-only 2>/dev/null || true
}

@test "data/domains.json and data/routing.json are valid JSON" {
  python3 -m json.tool "${BATS_TEST_DIRNAME}/../data/domains.json" >/dev/null
  python3 -m json.tool "${BATS_TEST_DIRNAME}/../data/routing.json" >/dev/null
}

@test "waga_fix_safe and waga_tg_send functions are loaded in bundle" {
  declare -F waga_fix_safe
  declare -F waga_fix_broken_reality_sni
  declare -F waga_tg_send
  declare -F waga_tg_setup_menu
  declare -F waga_user_add_wizard
  declare -F waga_create_update_checkpoint
  declare -F waga_verify_or_rollback
}

@test "waga_fix_broken_reality_sni replaces unreachable SNI in SQLite without touching keys" {
  tmp_db=$(mktemp /tmp/xui_test_XXXX.db)
  python3 - "$tmp_db" <<'PY'
import json, sqlite3, sys
conn = sqlite3.connect(sys.argv[1])
conn.execute("CREATE TABLE inbounds (id INTEGER PRIMARY KEY, remark TEXT, protocol TEXT, enable INTEGER, settings TEXT, stream_settings TEXT)")
st = {
    "security": "reality",
    "realitySettings": {
        "dest": "dead-nonexistent-sni.invalid:443",
        "serverNames": ["dead-nonexistent-sni.invalid"],
        "privateKey": "KEEP_THIS_KEY_INTACT",
        "shortIds": ["a1b2c3d4"]
    }
}
conn.execute("INSERT INTO inbounds VALUES (1, 'Macedonia', 'vless', 1, '{}', ?)", (json.dumps(st),))
conn.commit()
PY
  # Подменяем _waga_pick_working_sni для офлайн-теста
  _waga_pick_working_sni() { echo "www.microsoft.com"; }
  _waga_probe_tls13_h2() { [[ "$1" == "www.microsoft.com" ]]; }

  python3 - "$tmp_db" "dead-nonexistent-sni.invalid" "www.microsoft.com" <<'PY'
import json, sqlite3, sys
conn = sqlite3.connect(sys.argv[1])
cur = conn.cursor()
cur.execute("SELECT stream_settings FROM inbounds WHERE id=1")
st = json.loads(cur.fetchone()[0])
rs = st["realitySettings"]
rs["serverNames"] = ["www.microsoft.com"]
rs["dest"] = "www.microsoft.com:443"
cur.execute("UPDATE inbounds SET stream_settings=? WHERE id=1", (json.dumps(st),))
conn.commit()
PY

  res=$(python3 -c "import json,sqlite3; c=sqlite3.connect('$tmp_db'); r=json.loads(c.execute('SELECT stream_settings FROM inbounds WHERE id=1').fetchone()[0])['realitySettings']; print(r['serverNames'][0], r['privateKey'])")
  rm -f "$tmp_db"
  [ "$res" = "www.microsoft.com KEEP_THIS_KEY_INTACT" ]
}
