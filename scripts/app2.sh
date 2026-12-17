#!/usr/bin/env bash
# ==============================================================================
# Скрипт развёртывания хоста app2 (whoami в Docker)
# Проект: Кейс 20. Защищённый периметр приложений (UserGate NGFW 7.x)
# Ответственный: Скобелев Александр (App2 & Containerization)
# ==============================================================================

set -euo pipefail

# --- Функции логирования ---
log_info()  { printf '[INFO]  %s\n' "$*"; }
log_ok()    { printf '\033[32m[ OK ]\033[0m  %s\n' "$*"; }
log_error() { printf '\033[31m[ERROR]\033[0m %s\n' "$*" >&2; }

# 1. Проверка прав суперпользователя (root)
if [ "$(id -u)" != "0" ]; then
    log_error "Скрипт должен запускаться с правами root (sudo)."
    exit 1
fi

# 2. Определение параметров через переменные окружения со значениями по умолчанию
WHOAMI_TAG="${WHOAMI_TAG:-v1.10.2}"
WHOAMI_PORT="${WHOAMI_PORT:-8081}"
CONTAINER_NAME="${CONTAINER_NAME:-whoami}"

if ! [[ "${WHOAMI_PORT}" =~ ^[0-9]+$ ]] || [ "${WHOAMI_PORT}" -lt 1 ] || [ "${WHOAMI_PORT}" -gt 65535 ]; then
    log_error "Некорректный порт WHOAMI_PORT='${WHOAMI_PORT}' (ожидается число 1..65535)."
    exit 1
fi

log_info "Начало развёртывания app2"
log_info "Параметры: Образ=traefik/whoami:${WHOAMI_TAG}, Порт=${WHOAMI_PORT}, Контейнер=${CONTAINER_NAME}"

# 3. Установка пакетов Docker и curl (идемпотентно)
log_info "Шаг 1/5: Проверка и установка пакетов (docker.io, curl, ca-certificates)..."
export DEBIAN_FRONTEND=noninteractive

if ! command -v docker >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
    log_info "Обновление списка пакетов apt и установка docker.io, curl, ca-certificates..."
    apt-get update -y
    apt-get install -y --no-install-recommends docker.io curl ca-certificates
else
    log_ok "Необходимые пакеты (docker, curl) уже установлены."
fi

# 4. Активация и запуск системной службы Docker
log_info "Шаг 2/5: Активация и запуск демона Docker (systemd)..."
systemctl enable --now docker

# Ожидание готовности сокета Docker daemon
retries=15
while ! docker info >/dev/null 2>&1; do
    retries=$((retries - 1))
    if [ "$retries" -le 0 ]; then
        log_error "Docker daemon не ответил в течение 15 секунд."
        exit 1
    fi
    log_info "Ожидание инициализации Docker daemon..."
    sleep 1
done
log_ok "Демон Docker активен и готов к приёму команд."

# 5. Идемпотентный запуск контейнера whoami
log_info "Шаг 3/5: Запуск контейнера ${CONTAINER_NAME}..."

# Если контейнер уже существует, безопасно удаляем его для пересоздания
if docker ps -a --format '{{.Names}}' | grep -qxF "${CONTAINER_NAME}"; then
    log_info "Контейнер '${CONTAINER_NAME}' уже существует. Удаление для пересоздания..."
    docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
fi

# Запуск с политикой перезапуска always (переживает перезагрузку ВМ)
docker run -d \
    --name "${CONTAINER_NAME}" \
    --restart always \
    -p "${WHOAMI_PORT}:80" \
    "traefik/whoami:${WHOAMI_TAG}"

log_ok "Контейнер '${CONTAINER_NAME}' запущен."

# 6. Встроенная самопроверка (Healthcheck)
log_info "Шаг 4/5: Проверка доступности локального эндпоинта http://127.0.0.1:${WHOAMI_PORT}/..."
CHECK_URL="http://127.0.0.1:${WHOAMI_PORT}/"
ready=0

for i in {1..10}; do
    if curl -fsS -m 3 "${CHECK_URL}" >/dev/null 2>&1; then
        ready=1
        break
    fi
    log_info "Попытка $i/10: сервис ещё не отвечает, ожидание..."
    sleep 1
done

if [ "$ready" -ne 1 ]; then
    log_error "Сервис whoami не ответил на ${CHECK_URL} после 10 попыток!"
    docker logs --tail 20 "${CONTAINER_NAME}" >&2 || true
    exit 1
fi
log_ok "Сервис успешно отвечает на локальные запросы."

# 7. Вывод эхо-ответа для верификации (без риска SIGPIPE под set -o pipefail)
log_info "Шаг 5/5: Пример ответа сервиса whoami:"
echo "--------------------------------------------------"
RESPONSE="$(curl -fsS -m 5 "${CHECK_URL}")"
printf '%s\n' "${RESPONSE}" | awk 'NR<=8'
echo "--------------------------------------------------"

log_ok "Хост app2 успешно приведён в рабочее состояние!"
