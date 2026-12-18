#!/usr/bin/env bash
# Ответственный: Исмаилов Руслан
# Задача: идемпотентная загрузка CLI-команд на UserGate NGFW 7.4.3 по SSH (порт 2200)
set -euo pipefail

DRY_RUN=0
HARDEN_WAN="${UGW_HARDEN_WAN:-0}"
CLI_FILE=""

for arg in "$@"; do
    case "$arg" in
        --dry-run)
            DRY_RUN=1
            ;;
        --harden)
            HARDEN_WAN=1
            ;;
        -h|--help)
            echo "Использование: $0 [--dry-run] [--harden] [путь_к_cli_файлу]"
            echo "  --dry-run  вывести команды с подставленными переменными без отправки по SSH"
            echo "  --harden   оставить на внешней зоне только PROXY PORTAL (убрать 8001 и 2200)"
            exit 0
            ;;
        *)
            CLI_FILE="$arg"
            ;;
    esac
done

CLI_FILE="${CLI_FILE:-scripts/ugw-firewall.txt}"
if [ ! -f "$CLI_FILE" ]; then
    echo "Ошибка: файл команд '$CLI_FILE' не найден" >&2
    exit 1
fi

export UGW_PUBLIC_IP="${UGW_PUBLIC_IP:?Укажите белый IP шлюза в UGW_PUBLIC_IP}"
UGW_SSH_HOST="${UGW_SSH_HOST:-${UGW_HOST:-$UGW_PUBLIC_IP}}"
UGW_SSH_USER="${UGW_SSH_USER:-${UGW_USER:-Admin}}"
UGW_SSH_PORT="${UGW_SSH_PORT:-2200}"

export UGW_WAN_ZONE="${UGW_WAN_ZONE:-Wan}"
export UGW_DMZ_ZONE="${UGW_DMZ_ZONE:-DMZ}"
export UGW_MGMT_ZONE="${UGW_MGMT_ZONE:-MGMT}"
export UGW_PORTAL_ZONE="${UGW_PORTAL_ZONE:-$UGW_WAN_ZONE}"
export UGW_PORTAL_PORT="${UGW_PORTAL_PORT:-10443}"
export APP1_IP="${APP1_IP:-10.10.20.11}"
export APP2_IP="${APP2_IP:-10.10.20.12}"
export APP2_PUBLIC_PORT="${APP2_PUBLIC_PORT:-8081}"

if [ "$HARDEN_WAN" -eq 1 ]; then
    export UGW_WAN_SERVICES='"PROXY PORTAL"'
else
    export UGW_WAN_SERVICES="${UGW_WAN_SERVICES:-\"Admin Console\" \"CLI over SSH\" \"PROXY PORTAL\"}"
fi
export UGW_PORTAL_SERVICES="${UGW_PORTAL_SERVICES:-$UGW_WAN_SERVICES}"

render_commands() {
    local raw
    raw="$(tr -d '\r' < "$CLI_FILE" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$')"

    if command -v envsubst >/dev/null 2>&1; then
        printf '%s\n' "$raw" | envsubst '${UGW_PUBLIC_IP} ${UGW_WAN_ZONE} ${UGW_DMZ_ZONE} ${UGW_MGMT_ZONE} ${UGW_WAN_SERVICES} ${UGW_PORTAL_ZONE} ${UGW_PORTAL_SERVICES} ${UGW_PORTAL_PORT} ${APP1_IP} ${APP2_IP} ${APP2_PUBLIC_PORT} ${BASTION_OPS_PASSWORD}'
    elif command -v python3 >/dev/null 2>&1; then
        printf '%s\n' "$raw" | python3 -c '
import os, re, sys
text = sys.stdin.read()
sys.stdout.write(re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", lambda m: os.environ.get(m.group(1), m.group(0)), text))
'
    else
        while IFS= read -r line; do
            line="${line//\$\{UGW_PUBLIC_IP\}/$UGW_PUBLIC_IP}"
            line="${line//\$\{UGW_WAN_ZONE\}/$UGW_WAN_ZONE}"
            line="${line//\$\{UGW_DMZ_ZONE\}/$UGW_DMZ_ZONE}"
            line="${line//\$\{UGW_MGMT_ZONE\}/$UGW_MGMT_ZONE}"
            line="${line//\$\{UGW_WAN_SERVICES\}/$UGW_WAN_SERVICES}"
            line="${line//\$\{UGW_PORTAL_ZONE\}/$UGW_PORTAL_ZONE}"
            line="${line//\$\{UGW_PORTAL_SERVICES\}/$UGW_PORTAL_SERVICES}"
            line="${line//\$\{UGW_PORTAL_PORT\}/$UGW_PORTAL_PORT}"
            line="${line//\$\{APP1_IP\}/$APP1_IP}"
            line="${line//\$\{APP2_IP\}/$APP2_IP}"
            line="${line//\$\{APP2_PUBLIC_PORT\}/$APP2_PUBLIC_PORT}"
            line="${line//\$\{BASTION_OPS_PASSWORD\}/${BASTION_OPS_PASSWORD:-}}"
            printf '%s\n' "$line"
        done <<< "$raw"
    fi
}

if [ "$DRY_RUN" -eq 1 ]; then
    echo "=== DRY-RUN ($CLI_FILE) ==="
    render_commands
    exit 0
fi

if [[ "$CLI_FILE" == *"bastion"* ]] && [ -z "${BASTION_OPS_PASSWORD:-}" ]; then
    echo "Ошибка: для '$CLI_FILE' задайте переменную BASTION_OPS_PASSWORD" >&2
    exit 1
fi

ASKPASS_SCRIPT=""
BEFORE_FILE=""
AFTER_FILE=""

cleanup() {
    if [ -n "$ASKPASS_SCRIPT" ]; then rm -f "$ASKPASS_SCRIPT"; fi
    if [ -n "$BEFORE_FILE" ]; then rm -f "$BEFORE_FILE"; fi
    if [ -n "$AFTER_FILE" ]; then rm -f "$AFTER_FILE"; fi
    unset UGW_PASS SSH_ASKPASS SSH_ASKPASS_REQUIRE 2>/dev/null || true
}
trap cleanup EXIT

if [ "${UGW_USE_KEY:-0}" -ne 1 ]; then
    if [ -z "${UGW_PASS:-}" ]; then
        read -rsp "Пароль ${UGW_SSH_USER}@${UGW_SSH_HOST}: " UGW_PASS
        echo
    fi
    export UGW_PASS
    ASKPASS_SCRIPT="$(mktemp)"
    printf '#!/bin/sh\nprintf "%%s\\n" "$UGW_PASS"\n' > "$ASKPASS_SCRIPT"
    chmod 700 "$ASKPASS_SCRIPT"
    export SSH_ASKPASS="$ASKPASS_SCRIPT"
    export SSH_ASKPASS_REQUIRE=force
fi

run_ssh_cmd() {
    local cmd="$1"
    if [ "${UGW_USE_KEY:-0}" -eq 1 ]; then
        ssh -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new -p "$UGW_SSH_PORT" "${UGW_SSH_USER}@${UGW_SSH_HOST}" "$cmd"
    else
        ssh -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no -p "$UGW_SSH_PORT" "${UGW_SSH_USER}@${UGW_SSH_HOST}" "$cmd"
    fi
}

capture_snapshot() {
    local out_file="$1"
    {
        echo "--- ZONES ---"
        run_ssh_cmd "show network zone ${UGW_WAN_ZONE}" || true
        run_ssh_cmd "show network zone ${UGW_DMZ_ZONE}" || true
        run_ssh_cmd "show network zone ${UGW_MGMT_ZONE}" || true
        echo "--- FIREWALL ---"
        run_ssh_cmd "show network-policy firewall all" || true
        echo "--- NAT ---"
        run_ssh_cmd "show network-policy nat-routing all" || true
    } > "$out_file"
}

BEFORE_FILE="$(mktemp)"
AFTER_FILE="$(mktemp)"

echo "[1/3] Снятие снимка текущей конфигурации UserGate ($UGW_SSH_HOST:$UGW_SSH_PORT)..."
capture_snapshot "$BEFORE_FILE"

echo "[2/3] Применение команд из '$CLI_FILE'..."
while IFS= read -r -u 3 cmd || [ -n "$cmd" ]; do
    echo "  -> $cmd"
    run_ssh_cmd "$cmd" || true
done 3< <(render_commands)

if [ "$HARDEN_WAN" -eq 1 ]; then
    echo "ВНИМАНИЕ: на зоне ${UGW_WAN_ZONE} отключён CLI over SSH (2200), снимок после применения может быть недоступен снаружи."
else
    echo "[3/3] Снятие снимка после применения и сравнение изменений..."
    capture_snapshot "$AFTER_FILE"
    diff -u "$BEFORE_FILE" "$AFTER_FILE" || true
fi

echo "OK: конфигурация '$CLI_FILE' применена."
