#!/usr/bin/env bash
set -euo pipefail

UGW_HOST="${UGW_HOST:?Адрес управления UserGate (MGMT)}"
UGW_USER="${UGW_USER:-Admin}"
CLI_FILE="${1:-scripts/ugw-cli.txt}"

if [ ! -f "$CLI_FILE" ]; then
    echo "Файл команд $CLI_FILE не найден!"
    exit 1
fi

echo "Применение правил на UserGate $UGW_HOST..."
grep -v '^\s*#' "$CLI_FILE" | grep -v '^\s*$' \
  | ssh -tt "${UGW_USER}@${UGW_HOST}"
