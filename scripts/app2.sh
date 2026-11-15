#!/usr/bin/env bash
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Запустите от root"; exit 1; }

WHOAMI_TAG="${WHOAMI_TAG:-latest}"

echo "[1/3] Установка Docker..."
apt-get update -y
apt-get install -y docker.io curl
systemctl enable --now docker

echo "[2/3] Запуск whoami в контейнере..."
docker rm -f whoami >/dev/null 2>&1 || true
docker run -d \
  --name whoami \
  --restart always \
  -p 8081:80 \
  "traefik/whoami:${WHOAMI_TAG}"

echo "[3/3] Проверка работоспособности..."
sleep 2
curl -fsS -m 5 http://127.0.0.1:8081/ | head -n 5
echo "OK: whoami успешно отвечает"
