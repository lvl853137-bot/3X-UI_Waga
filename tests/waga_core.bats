#!/usr/bin/env bats

setup() {
  export WAGA_VERSION="1.5.2"
  export NO_COLOR=1
  export WAGA_ASCII=1
  source "${BATS_TEST_DIRNAME}/../scripts/waga.sh" --source-only 2>/dev/null || true
}

@test "semver comparison (_waga_ver_newer)" {
  run _waga_ver_newer "1.5.2" "1.5.1"
  [ "$status" -eq 0 ]

  run _waga_ver_newer "1.5.1" "1.5.2"
  [ "$status" -eq 1 ]

  run _waga_ver_newer "1.5.2" "1.5.2"
  [ "$status" -eq 1 ]
}

@test "domain validator (_waga_valid_domain)" {
  run _waga_valid_domain "vpn.example.com"
  [ "$status" -eq 0 ]

  run _waga_valid_domain "bad_domain..ru"
  [ "$status" -eq 1 ]

  run _waga_valid_domain "-invalid.com"
  [ "$status" -eq 1 ]
}

@test "port validator (_waga_valid_port)" {
  run _waga_valid_port "443"
  [ "$status" -eq 0 ]

  run _waga_valid_port "0"
  [ "$status" -eq 1 ]

  run _waga_valid_port "70000"
  [ "$status" -eq 1 ]

  run _waga_valid_port "abc"
  [ "$status" -eq 1 ]
}

@test "ipv4 validator (_waga_valid_ipv4)" {
  run _waga_valid_ipv4 "138.124.252.98"
  [ "$status" -eq 0 ]

  run _waga_valid_ipv4 "999.10.1.1"
  [ "$status" -eq 1 ]

  run _waga_valid_ipv4 "1.2.3"
  [ "$status" -eq 1 ]
}

@test "waga status --json outputs valid structure" {
  run waga_status --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"xui_active":'* ]]
  [[ "$output" == *'"xray":'* ]]
  [[ "$output" == *'"disk_pct":'* ]]
}

@test "waga_completion bash generates complete function" {
  run waga_completion bash
  [ "$status" -eq 0 ]
  [[ "$output" == *"complete -F _waga_complete waga"* ]]
}
