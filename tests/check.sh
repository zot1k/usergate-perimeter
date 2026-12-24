#!/usr/bin/env bash
# ==============================================================================
# Скрипт автоматизированной проверки периметра и доступности сервисов
# Проект: Кейс 20. Защищённый периметр приложений (UserGate NGFW 7.x)
# Ответственный: Скобелев Александр (совместно с командой)
# ==============================================================================

# Флаг -e намеренно не используется, чтобы скрипт не прерывался на первой
# неудачной проверке, а прошёл все тесты и вывел полный отчёт.
set -uo pipefail

# --- Справка ---
if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat <<'EOF'
Использование:
  UGW_PUBLIC_IP=<IP_или_домен_ugw> ./tests/check.sh

Необязательные переменные окружения:
  APP1_SCHEME         Протокол для app1 (по умолчанию: https)
  APP1_PORT           Порт публикации app1 на ugw (по умолчанию: 443)
  APP1_EXPECTED_CODE  Ожидаемый HTTP-код ответа app1 (по умолчанию: 401)
  APP1_BASIC_AUTH     Пара user:password для Basic Auth (если включена на app1)
  WHOAMI_PORT         Порт публикации app2/whoami на ugw (по умолчанию: 8081)
  UGW_PORTAL_PORT     Порт HTTPS Веб-портала (SSL VPN Bastion) ugw (по умолчанию: 10443)
  HTTP_TIMEOUT        Таймаут HTTP-проверок в секундах (по умолчанию: 5)
  TCP_TIMEOUT         Таймаут TCP-проверок закрытых портов в секундах (по умолчанию: 4)
EOF
    exit 0
fi

# --- Функции логирования и счётчики ---
PASS_COUNT=0
FAIL_COUNT=0
FAIL=0

info() { printf '[INFO] %s\n' "$*"; }
ok() {
    printf '\033[32m[ OK ]\033[0m %s\n' "$*"
    PASS_COUNT=$((PASS_COUNT + 1))
}
bad() {
    printf '\033[31m[FAIL]\033[0m %s\n' "$*"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    FAIL=1
}

# --- Проверка необходимых локальных утилит ---
for cmd in curl timeout tr sed; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        printf '\033[31m[ERROR]\033[0m Не найдена обязательная утилита: %s\n' "$cmd" >&2
        exit 2
    fi
done

# --- Подгрузка локального .env, если UGW_PUBLIC_IP не задан через окружение ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" || exit 2; pwd)"
ENV_FILE="${ENV_FILE:-${SCRIPT_DIR}/../.env}"
if [ -z "${UGW_PUBLIC_IP:-}" ] && [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck source=/dev/null
    . <(tr -d '\r' < "$ENV_FILE")
    set +a
fi

# --- Параметры проверки ---
UGW_PUBLIC_IP="${UGW_PUBLIC_IP:?Укажите внешний IP или домен шлюза ugw (UGW_PUBLIC_IP)}"
APP1_SCHEME="${APP1_SCHEME:-https}"
APP1_PORT="${APP1_PORT:-443}"
APP1_EXPECTED_CODE="${APP1_EXPECTED_CODE:-401}"
APP1_BASIC_AUTH="${APP1_BASIC_AUTH:-}"
WHOAMI_PORT="${WHOAMI_PORT:-8081}"
UGW_PORTAL_PORT="${UGW_PORTAL_PORT:-10443}"
HTTP_TIMEOUT="${HTTP_TIMEOUT:-5}"
TCP_TIMEOUT="${TCP_TIMEOUT:-4}"

# --- Временный файл для тела ответа whoami ---
WHOAMI_BODY_FILE="$(mktemp)" || {
    printf '\033[31m[ERROR]\033[0m Не удалось создать временный файл\n' >&2
    exit 2
}
trap 'rm -f "$WHOAMI_BODY_FILE"' EXIT

# --- Вспомогательная функция проверки закрытости TCP-порта снаружи ---
check_port_closed() {
    local port="$1"
    local description="$2"

    # $1 и $2 намеренно раскрываются внутри дочернего bash -c
    # shellcheck disable=SC2016
    if timeout "$TCP_TIMEOUT" bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$UGW_PUBLIC_IP" "$port" 2>/dev/null; then
        bad "Порт ${port}/TCP (${description}) ОТКРЫТ снаружи на ${UGW_PUBLIC_IP}"
    else
        ok "Порт ${port}/TCP (${description}) закрыт снаружи"
    fi
}

info "Запуск проверки периметра для UGW_PUBLIC_IP=${UGW_PUBLIC_IP}"
echo "--------------------------------------------------"

# 1. Проверка публикации панели Linux-dash (app1) через UserGate
if { [ "$APP1_SCHEME" = "http" ] && [ "$APP1_PORT" = "80" ]; } || \
   { [ "$APP1_SCHEME" = "https" ] && [ "$APP1_PORT" = "443" ]; }; then
    target_app1_url="${APP1_SCHEME}://${UGW_PUBLIC_IP}/"
else
    target_app1_url="${APP1_SCHEME}://${UGW_PUBLIC_IP}:${APP1_PORT}/"
fi

app1_curl_args=(-s -o /dev/null -w '%{http_code}' -m "$HTTP_TIMEOUT")
if [ "$APP1_SCHEME" = "https" ]; then
    app1_curl_args+=(-k)
fi
if [ -n "$APP1_BASIC_AUTH" ]; then
    app1_curl_args+=(-u "$APP1_BASIC_AUTH")
fi

app1_code="$(curl "${app1_curl_args[@]}" "$target_app1_url" || true)"
if [ "$app1_code" = "$APP1_EXPECTED_CODE" ]; then
    ok "app1 (Linux-dash) доступен через ugw: ${target_app1_url} (HTTP ${app1_code})"
else
    bad "app1 (Linux-dash) недоступен или неожиданный код на ${target_app1_url} (получен HTTP ${app1_code:-000}, ожидался ${APP1_EXPECTED_CODE})"
fi

# 2. Проверка публикации сервиса whoami (app2) через UserGate
whoami_url="http://${UGW_PUBLIC_IP}:${WHOAMI_PORT}/"
whoami_code="$(curl -sS -o "$WHOAMI_BODY_FILE" -w '%{http_code}' -m "$HTTP_TIMEOUT" "$whoami_url" 2>/dev/null || true)"
if [ "$whoami_code" = "200" ] && grep -iqE 'RemoteAddr|X-Forwarded-For' "$WHOAMI_BODY_FILE"; then
    ok "app2 (whoami) доступен через ugw: ${whoami_url} (HTTP 200, клиентские заголовки получены)"
    remote_info="$(grep -iE '^(RemoteAddr|X-Forwarded-For):' "$WHOAMI_BODY_FILE" 2>/dev/null | tr -d '\r' | tr '\n' ' ' | sed 's/[[:space:]]*$//' || true)"
    if [ -n "$remote_info" ]; then
        info "Данные клиента от whoami: ${remote_info}"
    fi
else
    bad "app2 (whoami) не отвечает корректно на ${whoami_url} (HTTP ${whoami_code:-000})"
fi

# 3. Проверка доступности SSH Bastion через Веб-портал (SSL VPN) UserGate
portal_url="https://${UGW_PUBLIC_IP}:${UGW_PORTAL_PORT}/"
portal_code="$(curl -sk -o /dev/null -w '%{http_code}' -m "$HTTP_TIMEOUT" "$portal_url" || true)"
if [[ "$portal_code" =~ ^(200|301|302|303|307|308|401)$ ]]; then
    ok "SSH Bastion (Веб-портал UserGate) отвечает по HTTPS на ${portal_url} (HTTP ${portal_code})"
else
    bad "SSH Bastion (Веб-портал UserGate) недоступен на ${portal_url} (HTTP ${portal_code:-000})"
fi

# 4. Негативные проверки периметра: непубличные порты должны быть закрыты из WAN
check_port_closed 22 "прямой SSH"
check_port_closed 8001 "веб-консоль управления UserGate"

# --- Итоговый отчёт ---
echo "--------------------------------------------------"
total_count=$((PASS_COUNT + FAIL_COUNT))
info "Итог проверки: всего=${total_count}, пройдено=${PASS_COUNT}, провалено=${FAIL_COUNT}"

exit "$FAIL"
