# Журнал выполненных команд по хостам стенда

В этот документ заносятся все команды, выполненные руками при первоначальной настройке хостов (Уровень 1), для последующей автоматизации в скрипты.

---

## 1. Хост `ugw` (UserGate NGFW 7.x)
- Дата инициализации:
- Версия ПО: UserGate 7.x
- Действия в веб-консоли / CLI:
  ```
  # Команды добавления зон и правил
  ```

---

## 2. Хост `bastion`
- ОС: Ubuntu 22.04 LTS
- IP (MGMT): 10.10.30.10
- Выполненные команды:
  ```bash
  # Добавление пользователя и правка sshd_config
  ```

---

## 3. Хост `app1`
- ОС: Ubuntu 22.04 LTS
- IP (DMZ): 10.10.20.11
- Выполненные команды:
  ```bash
  # Установка необходимых пакетов
  sudo apt update
  sudo apt install -y git nginx curl npm apache2-utils openssl

  # Создание директории под Linux Dash и клонирование репозитория
  sudo mkdir -p /opt/linux-dash
  sudo git clone --branch '2.0' --depth 1 https://github.com/tariqbuilds/linux-dash.git /opt/linux-dash

  # Установка зависимостей Linux Dash
  cd /opt/linux-dash
  sudo npm install --production

  # Создание системного пользователя для Linux Dash
  sudo useradd --system -s /usr/sbin/nologin -c 'Web Dashboard' linux-dash
  sudo chown -R linux-dash:linux-dash /opt/linux-dash

  # Написание systemd-юнита для Linux Dash
  sudo cat > /etc/systemd/system/linux-dash.service <<EOF
  [Unit]
  Description=Linux-dash
  After=network.target

  [Service]
  Type=exec

  User=linux-dash
  Group=linux-dash

  WorkingDirectory=/opt/linux-dash

  ExecStart=/usr/bin/node /opt/linux-dash/app/server/index.js --host 127.0.0.1 --port 8080

  Restart=always
  StartLimitIntervalSec=60
  StartLimitBurst=5

  [Install]
  WantedBy=multi-user.target
  EOF

  # Запуск Linux Dash
  sudo systemctl daemon-reload
  sudo systemctl enable linux-dash
  sudo systemctl start linux-dash

  # Написание конфигурации nginx
  sudo cat > /etc/nginx/conf.d/linux-dash.conf <<'EOF'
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
      isten 443 ssl;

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

  sudo rm -f /etc/nginx/sites-enabled/default

  mkdir -p /etc/nginx/ssl
  openssl req -x509 -nodes -days 365 \
        -newkey rsa:2048 \
        -keyout /etc/nginx/ssl/linux_dash.key \
        -out /etc/nginx/ssl/linux_dash.crt
  chown root:root /etc/nginx/ssl/linux_dash.key
  chown root:root /etc/nginx/ssl/linux_dash.crt
  chmod 400 /etc/nginx/ssl/linux_dash.key
  chmod 644 /etc/nginx/ssl/linux_dash.crt

  mkdir -p /etc/nginx/auth/
  sudo htpasswd -c /etc/nginx/auth/linux_dash_passwd example
  chown www-data:www-data /etc/nginx/auth/linux_dash_passwd
  chmod 400 /etc/nginx/auth/linux_dash_passwd

  # Проверка конфигурации и загрузка новой конфигурации
  sudo nginx -t
  sudo systemctl reload nginx
  ```

---

## 4. Хост `app2`
- ОС: Ubuntu 22.04 LTS
- IP (DMZ): 10.10.20.12
- Выполненные команды:
  ```bash
  # Установка Docker и запуск whoami
  ```
