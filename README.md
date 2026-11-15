# Кейс 20. Защищённый периметр приложений: ручная настройка и Bash-скрипты

Профиль: «Инженерия программных продуктов: ИИ в разработке и развёртывании»  
Трек: DevOps. 1 курс, 1 семестр.  
Технологии: **UserGate NGFW 7.x, Selectel Cloud, Ubuntu, Nginx, Docker, Bash, ShellCheck, Git**.

---

## 🏗 Архитектура стенда

- **`ugw`** — UserGate NGFW 7.x (Шлюз периметра). Подключен к сетям: `WAN`, `DMZ`, `MGMT`.
- **`bastion`** — SSH-бастион (Сеть `MGMT`). Доступен снаружи только через DNAT на `ugw`.
- **`app1`** — Linux-dash (панель хоста) за Nginx с JSON-логированием (Сеть `DMZ`, порт 80).
- **`app2`** — whoami (эхо-сервис в Docker) (Сеть `DMZ`, порт 8081).
- **`siem`** — Сервер сбора логов / UserGate Log Analyzer (Сеть `MGMT`).

---

## 👥 Команда проекта и зоны ответственности

| Роль | Участник | Ответственность | Скрипты / Артефакты |
| :--- | :--- | :--- | :--- |
| **Lead Architect & SecOps** | @zot1k | Сети в Selectel, архитектура периметра, UserGate Log Analyzer / SIEM, расследование инцидентов | Топология сетей, аналитика логов, PR-ревью |
| **App1 Engineer** | TBD | Linux-dash + Nginx JSON log format | `scripts/app1.sh` |
| **App2 Engineer** | TBD | Docker Engine + whoami контейнер | `scripts/app2.sh` |
| **Bastion Engineer** | TBD | SSH hardening, ключи команды, ProxyJump | `scripts/bastion.sh` |
| **Firewall & QA Automation** | TBD | Маршрутизация ugw, NAT/DNAT, автотесты | `scripts/ugw-cli.txt`, `scripts/apply-ugw.sh`, `tests/check.sh` |

---

## 📂 Структура репозитория

```
case20-perimeter/
├── docs/
│   ├── commands.md      # Журнал выполненных команд по хостам
│   └── network.md       # Таблица IP-адресации и правила маршрутизации
├── scripts/
│   ├── app1.sh          # Скрипт развертывания Linux-dash + Nginx
│   ├── app2.sh          # Скрипт развертывания whoami в Docker
│   ├── apply-ugw.sh     # Применение конфигурации CLI на UserGate
│   ├── bastion.sh       # Настройка SSH-бастиона и ключей
│   └── ugw-cli.txt      # Конфигурационные команды для UserGate CLI
├── tests/
│   └── check.sh         # Скрипт автоматической проверки периметра
├── .gitignore
└── README.md
```

---

## 🚀 Правила разработки (Workflow)

1. **Прямой push в `main` ЗАПРЕЩЁН.**
2. Для каждого хоста создается отдельная ветка:
   - `feat/app1`
   - `feat/app2`
   - `feat/bastion`
   - `feat/ugw-rules`
3. Скрипты обязаны:
   - Начинаться с `#!/usr/bin/env bash` и `set -euo pipefail`
   - Быть **идемпотентными** (повторный запуск не приводит к ошибкам или дублям)
   - Успешно проходить проверку линтером `shellcheck`
4. После готовности оформляется **Pull Request** в ветку `main`.
