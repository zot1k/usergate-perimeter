#!/usr/bin/env bash

set -euo pipefail

die() {
    echo $1 >&2
    exit 1
}


#  Проверка наличия root

if (( EUID != 0 )); then
    echo 'Ошибка: требуются права root'
    exit 1
fi

#  Определение переменных

LINUX_DASH_REPO="${LINUX_DASH_REPO:-https://github.com/tariqbuilds/linux-dash}"
LINUX_DASH_TAG="${LINUX_DASH_TAG:-2.0}"
LINUX_DASH_EXEC="${LINUX_DASH_EXEC:-/usr/bin/node /opt/linux-dash/app/server/index.js --host 127.0.0.1 --port 8080}"


#  Установка зависимостей

echo "[1/5] Установка нужных пакетов"

apt update
apt install -y git nginx curl npm


#  Клонирование и установка зависимостей Linux Dash

echo "[2/5] Клонирование Linux Dash из $LINUX_DASH_REPO и установка зависимостей"

mkdir -p /opt/linux-dash

if [ ! -d /opt/linux-dash/.git ]; then
    git clone --quiet "$LINUX_DASH_REPO" /opt/linux-dash
    git config --global --add safe.directory /opt/linux-dash
fi

git -C /opt/linux-dash fetch --quiet --all
git -C /opt/linux-dash checkout --quiet --detach "refs/tags/$LINUX_DASH_TAG"

npm install --quiet --prefix /opt/linux-dash --production


#  Создание и запуск systemd-юнита для Linux Dash

echo "[3/5] Cоздание и запуск systemd-юнита"

id linux-dash &> /dev/null || useradd --system --shell /usr/sbin/nologin --comment 'Web Dashboard' linux-dash
chown -R linux-dash:linux-dash /opt/linux-dash

cat > /etc/systemd/system/linux-dash.service <<EOF
[Unit]
Description=Linux-dash
After=network.target

StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple

User=linux-dash
Group=linux-dash

WorkingDirectory=/opt/linux-dash

ExecStart=$LINUX_DASH_EXEC

Restart=always

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable linux-dash
systemctl start linux-dash


#  Настройка Nginx reverse-proxy

echo "[4/5] Настройка Nginx reverse-proxy c Json-логами"

cat > /etc/nginx/conf.d/linux-dash.conf <<'EOF'
log_format linux_dash_json escape=json '{'
    '"time":"$time_iso8601",'
    '"remote":"$remote_addr",'
    '"xff":"$http_x_forwarded_for",'
    '"method":"$request_method",'
    '"uri":"$request_uri",'
    '"status":$status,'
    '"bytes":$body_bytes_sent,'
    '"rt":$request_time'
'}';

server {
    listen 80 default_server;

    access_log /var/log/nginx/linux_dash_access.json linux_dash_json;

    location / {
        proxy_pass http://127.0.0.1:8080;

        proxy_http_version 1.1;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Host $host;

        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        proxy_redirect off;
    }
}
EOF

rm -f /etc/nginx/sites-enabled/default

nginx -t || die "Ошибка: некорректная конфигурация nginx"

systemctl reload nginx || systemctl restart nginx


#  Проверка работы

echo "[5/5] Проверка работы"

curl -fsS -m 5 -o /dev/null http://127.0.0.1/ && echo "OK: панель отвечает"