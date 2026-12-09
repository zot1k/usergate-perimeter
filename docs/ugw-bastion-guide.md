# SSH Bastion на базе Веб-портала (SSL VPN) UserGate NGFW 7.4.3

## Назначение

Вместо отдельной Linux-ВМ под бастион доступ по SSH к хостам в DMZ (`app1`, `app2`) организован через встроенный **Веб-портал (SSL VPN)** шлюза `ugw`.

- Снаружи открыт только HTTPS-порт Веб-портала (`10443/TCP`), прямой `22/TCP` из `Wan` в `DMZ` закрыт.
- Вход идёт через браузер с аутентификацией по локальной базе UserGate (профиль `Bastion-Local-Auth`, группа `bastion-admins`).
- Сам UserGate подключается к `app1` и `app2` из внутренней сети и логирует события доступа.

Конфигурация проверена на локальной ВМ (`UserGate NGFW 7.4.3.549285R`, развёртывание с чистого состояния и повторный запуск без дублей) и на облачном стенде в Selectel.

---

## Переменные для `scripts/ugw-bastion-config.txt`

Пароли и адреса не хранятся в репозитории. Перед применением конфига задаются переменные окружения:

| Переменная | Назначение | Пример (Selectel) | Пример (локальная ВМ) |
| :--- | :--- | :--- | :--- |
| `BASTION_OPS_PASSWORD` | Пароль пользователя `ops` для входа на портал | задаётся вручную | `LabOps2026!` |
| `UGW_SSH_HOST` | IP для подключения по CLI SSH (порт `2200`) | `<IP управления или белый IP ugw>` | `192.168.1.35` |
| `UGW_PUBLIC_IP` | Публичный IP или домен Веб-портала (`hostname`) | `<белый IP ugw>` | `192.168.1.35` |
| `UGW_PORTAL_ZONE` | Точное имя зоны с учётом регистра | `Wan` | `Management` |
| `UGW_PORTAL_SERVICES` | Полный список сервисов на зоне (см. примечание ниже) | `'"Admin Console" "CLI over SSH" "PROXY PORTAL"'` (на настройке) или `'"PROXY PORTAL"'` (финально) | `'"Admin Console" "CLI over SSH" "PROXY PORTAL"'` |
| `UGW_PORTAL_PORT` | Порт Веб-портала (не пересекается с `80`/`443` и `8001`) | `10443` | `10443` |
| `APP1_IP` | Внутренний IP хоста `app1` в DMZ | `10.10.20.11` | `10.10.20.11` |
| `APP2_IP` | Внутренний IP хоста `app2` в DMZ | `10.10.20.12` | `10.10.20.12` |

> **Важно про `UGW_PORTAL_SERVICES`:** в UserGate NGFW 7.4.3 команда `set network zone <zone> enabled-services [ ... ]` **полностью перезаписывает** список сервисов на зоне (оператор добавления `+` на этой сборке не поддерживается). Перед применением посмотрите текущие сервисы командой `show network zone <zone>`, чтобы случайно не отключить `Admin Console` или `CLI over SSH` на единственном активном интерфейсе.

---

## Применение конфигурации через CLI (важно для `apply-ugw.sh`)

На UserGate NGFW 7.4.3:
- Передача файла через `pipe | ssh -tt` не срабатывает (CLI закрывает сессию на `EOF` до выполнения команд).
- Флаг `ssh -n` также посылает `EOF` на stdin и может обрывать выполнение команд (`channel 0: protocol error: close rcvd twice`). Поэтому в цикле нужно читать команды из отдельного файлового дескриптора (`3< <(...)`) **без `-n`**.
- Рабочий способ — построчный запуск в режиме `ssh exec` на порт **TCP 2200**. В этом режиме CLI сразу принимает команды конфигурации без `configure` и `exit`.

Пример применения на Linux / WSL (пароль `Admin` вводится 1 раз через `SSH_ASKPASS_REQUIRE=force`, очистка `\r` защищает от Windows `CRLF`):

```bash
export BASTION_OPS_PASSWORD='<пароль_ops>'
export UGW_SSH_HOST='<IP_для_SSH_2200>'
export UGW_PUBLIC_IP='<белый_IP_портала>'
export UGW_PORTAL_ZONE='Wan'
export UGW_PORTAL_SERVICES='"Admin Console" "CLI over SSH" "PROXY PORTAL"'
export UGW_PORTAL_PORT='10443'
export APP1_IP='10.10.20.11'
export APP2_IP='10.10.20.12'

# Обязательная проверка, чтобы не отправить пустой список сервисов
: "${BASTION_OPS_PASSWORD:?}" "${UGW_SSH_HOST:?}" "${UGW_PUBLIC_IP:?}" "${UGW_PORTAL_ZONE:?}" "${UGW_PORTAL_SERVICES:?}"

read -rsp "Admin password: " UGW_PASS; echo
export UGW_PASS SSH_ASKPASS_REQUIRE=force SSH_ASKPASS=/tmp/ugw_askpass.sh
printf '#!/bin/sh\nprintf "%%s\\n" "$UGW_PASS"\n' > "$SSH_ASKPASS" && chmod 700 "$SSH_ASKPASS"

while IFS= read -r -u 3 cmd || [ -n "$cmd" ]; do
  ssh -o LogLevel=ERROR -o PubkeyAuthentication=no -p 2200 "Admin@${UGW_SSH_HOST}" "$cmd" || true
done 3< <(
  tr -d '\r' < scripts/ugw-bastion-config.txt \
    | grep -v '^\s*#' \
    | grep -v '^\s*$' \
    | envsubst '${BASTION_OPS_PASSWORD} ${UGW_PUBLIC_IP} ${UGW_PORTAL_ZONE} ${UGW_PORTAL_SERVICES} ${UGW_PORTAL_PORT} ${APP1_IP} ${APP2_IP}'
)

rm -f "$SSH_ASKPASS"
unset UGW_PASS SSH_ASKPASS SSH_ASKPASS_REQUIRE
```

Примечания:
- На Windows в Git Bash с очень свежим `OpenSSH 10.6+` при обрыве `channel 0: protocol error: close rcvd twice` используйте системный Windows `OpenSSH 9.5` (`/c/Windows/System32/OpenSSH/ssh.exe`) и `.cmd`-обёртку для `SSH_ASKPASS`.
- Повторный запуск безопасен: `set`-команды обновляют параметры, а дубликаты закладок по URL блокируются самим UserGate (`Error: Url duplicate`).
- Предупреждение `oclose packet referred to nonexistent channel 0` в конце одиночной SSH-команды — особенность SSH-сервера UserGate 7.4.3, на выполнение команды не влияет.
- Проверка результата после применения:
  ```bash
  ssh -p 2200 "Admin@${UGW_SSH_HOST}" "show network zone ${UGW_PORTAL_ZONE}"
  ssh -p 2200 "Admin@${UGW_SSH_HOST}" "show settings general proxy-portal"
  ssh -p 2200 "Admin@${UGW_SSH_HOST}" "show global-portal web-portal"
  ```

---

## Инструкция подключения к DMZ (`app1`, `app2`)

1. Если подключаетесь к облачному стенду в Selectel, **полностью отключите сторонний VPN** на ПК (добавления IP в исключения при TUN-режиме часто недостаточно — нестандартные порты `2200` и `10443` могут перехватываться и обрываться).
2. Откройте в браузере:
   ```text
   https://<UGW_PUBLIC_IP>:10443
   ```
3. Примите предупреждение браузера о самоподписанном сертификате.
4. Войдите под учётной записью `ops` (или своей локальной учёткой из группы `bastion-admins`).
5. В разделе **Закладки** выберите:
   - `app1-ssh` (`ssh://10.10.20.11`) — хост Linux-dash + Nginx
   - `app2-ssh` (`ssh://10.10.20.12`) — хост Docker + whoami
6. В открывшемся браузерном SSH-терминале введите логин и пароль целевого Linux-сервера.

---

## Проверка логов и безопасности

- **Журнал событий UserGate** (`Журналы и отчёты -> Журнал событий`, экспортируется в Log Analyzer):
  - Компонент **`Веб-портал`** — успешные и неудачные входы на портал с именем пользователя (`ops`).
  - Компонент **`Веб-портал SSH`** — попытки открытия SSH-терминала до хостов DMZ с IP источника.
- **Обязательные проверки периметра:**
  - Порт `10443/TCP` отвечает по HTTPS (открывается форма входа портала).
  - После завершения настройки периметра на внешней зоне (`Wan`) отключены `Admin Console` (`8001/TCP`) и `CLI over SSH` (`2200/TCP`), а прямой доступ на `22/TCP` из `Wan` в `DMZ` закрыт.

---

## Требования к смежным конфигам команды

- **Firewall (`scripts/ugw-firewall.txt`):**
  - Не вешать DNAT на порт `10443/TCP` внешней зоны.
  - Оставить сервис `"PROXY PORTAL"` включённым на внешней зоне (`Wan`).
  - Разрешить трафик `TCP 22` от шлюза `ugw` к `10.10.20.11` и `10.10.20.12`, прямой `TCP 22` из `Wan` в `DMZ` запретить.
- **Автотесты (`tests/check.sh`):**
  - Вместо старой проверки `ssh -p 2222` / `ssh -J` проверять ответ HTTPS на `https://$UGW_PUBLIC_IP:10443` и недоступность портов `22` и `8001` снаружи.
