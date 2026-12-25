#!/usr/bin/env bash

set -euo pipefail

die() {
    echo "$1" >&2
    exit 1
}

help() {
    cat << EOF
Использование: $0 [ОПЦИИ]

Описание:
    Скрипт выполняет настройку хоста app1. Параметры берутся из
    файла с переменными .env (.env находится на 1 директорию выше
    рабочей директории), либо берется файл указанный после флага
    --env-file.

Опции:
    -h, --help            Показать справку
        --env-file ФАЙЛ   Указать файл с переменными окружения

Примеры:
    $0 --env-file .env
    $0 --help
EOF
}

parse_args() {

    while (( $# > 0 )); do
        case "$1" in

            -h|--help)
                help

                exit 0
                ;;

            --env-file)
                (( $# >= 2 )) || die "Ошибка: для --env-file не указан файл"

                ENV_FILE="$2"

                shift 2
                ;;

            *)
                help >&2

                die "Ошибка: неизвестный аргумент: $1"
                ;;
        esac
    done
}

import_env_variables() {
    
    local env_file="${ENV_FILE:-../.env}"

    [[ "$env_file" == */* ]] || env_file="./$env_file"

    [[ -f "$env_file" && -r "$env_file" ]] || die "Ошибка: не удается прочитать файл: $env_file"

    # shellcheck source=/dev/null
    source "$env_file"

}


# Разбор аргументов

parse_args "$@"


#  Проверка наличия root

if (( EUID != 0 )); then
    echo 'Ошибка: требуются права root'
    exit 1
fi


#  Определение переменных

import_env_variables

[[ -n "${NGINX_AUTH:-}" ]] || die "Ошибка: отсутствует переменная NGINX_AUTH"

LINUX_DASH_REPO="${LINUX_DASH_REPO:-https://github.com/tariqbuilds/linux-dash}"
LINUX_DASH_TAG="${LINUX_DASH_TAG:-2.0}"
LINUX_DASH_EXEC="${LINUX_DASH_EXEC:-/usr/bin/node /opt/linux-dash/app/server/index.js --host 127.0.0.1 --port 8080}"


#  Установка зависимостей

echo "[1/5] Установка нужных пакетов"

apt update -qq
apt install -qq --yes git nginx curl npm openssl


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
systemctl restart linux-dash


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
    listen 80;
    
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;

    ssl_certificate /etc/nginx/ssl/linux_dash.crt;
    ssl_certificate_key /etc/nginx/ssl/linux_dash.key;

    access_log /var/log/nginx/linux_dash_access.json linux_dash_json;

    location / {
        auth_basic "Restricted Area";
        auth_basic_user_file /etc/nginx/auth/linux_dash_passwd;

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

mkdir -p /etc/nginx/ssl

if [[ ! -f /etc/nginx/ssl/linux_dash.crt || ! -f /etc/nginx/ssl/linux_dash.key ]]; then
    openssl req -x509 -nodes -days 365 \
        -newkey rsa:2048 \
        -subj "/CN=linux-dash" \
        -keyout /etc/nginx/ssl/linux_dash.key \
        -out /etc/nginx/ssl/linux_dash.crt
fi

chown root:root /etc/nginx/ssl/linux_dash.key
chown root:root /etc/nginx/ssl/linux_dash.crt
chmod 400 /etc/nginx/ssl/linux_dash.key
chmod 644 /etc/nginx/ssl/linux_dash.crt

mkdir -p /etc/nginx/auth/
echo "$NGINX_AUTH" > /etc/nginx/auth/linux_dash_passwd
chown www-data:www-data /etc/nginx/auth/linux_dash_passwd
chmod 400 /etc/nginx/auth/linux_dash_passwd

nginx -t || die "Ошибка: некорректная конфигурация nginx"

systemctl reload nginx || systemctl restart nginx


#  Проверка работы

echo "[5/5] Проверка работы"

curl -fsS -m 5 --retry 5 --retry-connrefused -o /dev/null http://127.0.0.1:8080/ || die "Ошибка: Linux Dash не отвечает"

code=$(curl -ksS -m 5 -o /dev/null -w '%{http_code}' https://127.0.0.1/) || die "Ошибка: nginx недоступен"
[[ "$code" == 401 ]] || die "Ошибка: ожидался код 401, получен $code"

echo "OK: панель отвечает, авторизация включена"