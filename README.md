# Кейс 20. Защищённый периметр приложений на базе UserGate NGFW 7.x

Профиль: «Инженерия программных продуктов: ИИ в разработке и развёртывании»  
Трек: DevOps. 1 курс, 1 семестр.  
Стек: **UserGate NGFW 7.x (CLI & Web), UserGate Log Analyzer, SSL VPN / SSH Proxy, Selectel Cloud, Ubuntu, Nginx, Docker, Bash, Git**.

---

## 🏗 Архитектура стенда (Целевая схема с правками)

Шлюз **`ugw` (UserGate NGFW 7.x)** является **единственной точкой входа** и совмещает в себе:
1. **L3/L4/L7 Межсетевой экран и NAT/DNAT** (публикация веб-приложений).
2. **Встроенный SSH Bastion / Jump Host** — защищённый терминальный доступ к серверам приложений через механизмы UserGate (SSH Proxy / инспектирование сессий / SSL VPN), без использования отдельного Linux-хоста под бастион.
3. **UserGate Log Analyzer / Syslog Collector** — централизованный сбор, мониторинг и анализ всех событий безопасности и сетевых подключений.

### 🌐 Сегментация сетей:
- **`WAN`** — внешняя сеть (публичный IP на интерфейсе UserGate).
- **`DMZ`** (`192.168.0.0/24`) — сегмент защищаемых приложений (без белых IP, SSH доступен только через UserGate):
  - **`app1`** (`192.168.0.4`): Linux-dash за Nginx с HTTPS, basic-auth и JSON-логированием (порты 80 → 443).
  - **`app2`** (`192.168.0.5`): whoami в Docker-контейнере (порт 8081).
- **`MGMT`** (изолированная подсеть, подробнее в [`docs/network.md`](docs/network.md)) — сегмент управления и аналитики (доступ только через UserGate SSL VPN):
  - **`ugw-mgmt`**: интерфейс управления UserGate (порт 8001 закрыт снаружи!).
  - **`log-analyzer`**: UserGate Log Analyzer (приёмник журналов безопасности и трафика).

---

## 👥 Команда проекта и распределение ролей

| Роль | Участник | Зона ответственности | Скрипты / Артефакты |
| :--- | :--- | :--- | :--- |
| **Lead Architect & SecOps** | **Джунгуров Давид** | Инфраструктура в Selectel (сети WAN/DMZ/MGMT, ВМ), Git-репозиторий, развертывание и настройка UserGate Log Analyzer | Топология сетей (`docs/network.md`), развертывание Log Analyzer, PR-ревью |
| **Security & SSH Bastion** | **Лебедев Владислав** | Реализация **SSH Bastion / Jump Host** на базе UserGate NGFW, аутентификация, профили инспектирования SSH-сессий, SSL VPN | `scripts/ugw-bastion-config.txt`, руководство по подключению к DMZ |
| **Firewall & Network Rules** | **Исмаилов Руслан** | Зоны безопасности UserGate, правила L3/L4 фильтрации, правила NAT/DNAT для публикации веб-сервисов | `scripts/ugw-firewall.txt`, `scripts/apply-ugw.sh` |
| **App1 & Web Proxy** | **Кетов Александр** | Развёртывание Linux-dash на хосте `app1`, настройка Nginx reverse-proxy с JSON-форматом логов | `scripts/app1.sh` |
| **App2 & Containerization** | **Скобелев Александр** | Развёртывание Docker Engine на хосте `app2`, запуск и авторестарт контейнера whoami, автотесты | `scripts/app2.sh`, `tests/check.sh` |

---

## 📂 Структура репозитория

```
case20-perimeter/
├── docs/
│   ├── commands.md              # Журнал выполненных команд
│   ├── network.md               # Топология сетей, IP-адреса и правила потоков
│   └── ugw-bastion-guide.md     # Инструкция по SSH-jump через UserGate
├── scripts/
│   ├── app1.sh                  # Развертывание Linux-dash + Nginx JSON logs
│   ├── app2.sh                  # Развертывание whoami в Docker
│   ├── apply-ugw.sh             # Скрипт загрузки конфигурации на UserGate CLI
│   ├── ugw-firewall.txt         # Конфиг зон, правил фильтрации и DNAT
│   └── ugw-bastion-config.txt   # Конфиг встроенного SSH Bastion / Proxy
├── tests/
│   └── check.sh                 # Скрипт автоматизированной проверки периметра
├── .gitignore
└── README.md
```

---

## 🚀 Правила разработки (Workflow)

1. **Прямой push в `main` ЗАПРЕЩЁН.**
2. Работа строго через ветки: `feat/app1`, `feat/app2`, `feat/ugw-firewall`, `feat/ugw-bastion`, `feat/log-analyzer`.
3. Все Bash-скрипты проверяются через `shellcheck` и должны быть идемпотентными (`set -euo pipefail`).
4. Мерж в `main` только через Pull Request.
