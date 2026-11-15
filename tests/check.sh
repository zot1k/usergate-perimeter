#!/usr/bin/env bash
set -u

PUB="${UGW_PUBLIC_IP:?Не задан публичный IP UserGate (UGW_PUBLIC_IP)}"
SSHP="${BASTION_PORT:-2222}"
FAIL=0

ok()  { echo -e "[\e[32m OK \e[0m] $1"; }
bad() { echo -e "[\e[31mFAIL\e[0m] $1"; FAIL=1; }

echo "=== Запуск тестов периметра ($PUB) ==="

# 1. Проверка доступности панели Linux-dash
[ "$(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://$PUB/")" = "200" ] \
  && ok "Панель Linux-dash доступна через UGW (порт 80)" \
  || bad "Панель Linux-dash недоступна"

# 2. Проверка whoami
curl -fsS -m 5 "http://$PUB:8081/" | grep -iq "RemoteAddr\|X-Forwarded-For" \
  && ok "whoami отвечает, заголовки клиента передаются" \
  || bad "whoami недоступен или заголовки отсутствуют"

# 3. Проверка закрытости лишних портов снаружи
timeout 5 bash -c "</dev/tcp/$PUB/22" 2>/dev/null \
  && bad "КРИТИЧНО: порт 22 открыт напрямую снаружи!" \
  || ok "Прямой SSH (порт 22) закрыт снаружи"

timeout 5 bash -c "</dev/tcp/$PUB/8001" 2>/dev/null \
  && bad "КРИТИЧНО: веб-консоль UserGate (8001) торчит в интернет!" \
  || ok "Веб-консоль UserGate закрыта снаружи"

# 4. Проверка бастиона через DNAT
timeout 8 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -p "$SSHP" ops@"$PUB" 'hostname' 2>/dev/null | grep -iq bastion \
  && ok "SSH до бастиона работает через DNAT (порт $SSHP)" \
  || bad "SSH до бастиона через DNAT не отвечает"

echo "=== Итог проверок: $FAIL ошибок ==="
exit "$FAIL"
