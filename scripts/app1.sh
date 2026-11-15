#!/usr/bin/env bash
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Запустите от root"; exit 1; }

LD_REPO="${LD_REPO:-https://github.com/tariqbuilds/linux-dash}"
LD_REF="${LD_REF:?Укажите тег или коммит Linux-dash}"
LD_EXEC="${LD_EXEC:?Команда запуска бэкенда из README (порт 8080, адрес 127.0.0.1)}"

echo "[1/5] Установка пакетов..."
apt-get update -y
apt-get install -y nginx git curl

echo "[2/5] Клонирование Linux-dash $LD_REF..."
[ -d /opt/linux-dash/.git ] || git clone "$LD_REPO" /opt/linux-dash
git -C /opt/linux-dash fetch --all --quiet
git -C /opt/linux-dash checkout --quiet "$LD_REF"

echo "[3/5] Создание systemd-сервиса..."
cat > /etc/systemd/system/linuxdash.service <<EOF
[Unit]
Description=Linux-dash Host Monitor
After=network.target

[Service]
WorkingDirectory=/opt/linux-dash
ExecStart=$LD_EXEC
Restart=always
User=root

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now linuxdash

echo "[4/5] Настройка Nginx с JSON-логированием..."
cat > /etc/nginx/conf.d/lab.conf <<'EOF'
log_format lab_json escape=json '{"time":"$time_iso8601","remote":"$remote_addr",'
  '"xff":"$http_x_forwarded_for","method":"$request_method","uri":"$request_uri",'
  '"status":$status,"bytes":$body_bytes_sent,"rt":$request_time}';

server {
  listen 80 default_server;
  access_log /var/log/nginx/lab_access.json lab_json;

  location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  }
}
EOF

rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx || systemctl restart nginx

echo "[5/5] Проверка работоспособности..."
curl -fsS -m 5 -o /dev/null http://127.0.0.1/ && echo "OK: панель Linux-dash успешно отвечает"
