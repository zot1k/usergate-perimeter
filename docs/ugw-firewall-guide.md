# Межсетевой экран, зоны и NAT/DNAT на UserGate NGFW (`ugw`)

Документация к конфигурации `scripts/ugw-firewall.txt` и скрипту загрузки `scripts/apply-ugw.sh`.

## Реализованная политика безопасности

1. **Зоны безопасности:**
   - `Wan` — внешняя зона. На этапе настройки разрешены `"Admin Console"`, `"CLI over SSH"`, `"PROXY PORTAL"`; в финальном режиме (`--harden`) остаётся только `"PROXY PORTAL"` (`10443/TCP`), порты `8001` и `2200` снаружи закрыты.
   - `DMZ` (`10.10.20.0/24`) — сегмент серверов `app1` (`10.10.20.11`) и `app2` (`10.10.20.12`). Включён `antispoof-enable on`, управление шлюзом с DMZ отключено (`"Any ICMP"`).
   - `MGMT` (`10.10.30.0/24`) — зона управления (`Admin Console`, `CLI over SSH`, `Any ICMP`).

2. **Правила фильтрации (принцип «запрещено всё, кроме», с логированием `rule_log(session)`):**
   1. `DENY`: прямой `SSH (22/TCP)` из `Wan` в `DMZ`.
   2. `PASS`: `Wan -> DMZ` к `app1` (`10.10.20.11`) по `HTTP`/`HTTPS`.
   3. `PASS`: `Wan -> DMZ` к `app2` (`10.10.20.12`) по `TCP-8081`.
   4. `PASS`: доступ по `SSH (22/TCP)` к `app1` (`10.10.20.11`) для встроенного бастиона `ugw` и `MGMT`.
   5. `PASS`: доступ по `SSH (22/TCP)` к `app2` (`10.10.20.12`) для встроенного бастиона `ugw` и `MGMT` (`Wan` уже заблокирован правилом 1).
   6. `PASS`: исходящие `HTTP`, `HTTPS`, `DNS` из `DMZ` в `Wan` (для обновлений пакетов, GitHub, Docker Hub).
   7. `PASS`: `MGMT -> DMZ` (администрирование и мониторинг).
   8. `DENY`: `DMZ -> MGMT` (изоляция сегмента управления).
   9. `DENY`: любой другой трафик из `Wan`.

3. **NAT / DNAT (с учётом Selectel Floating IP `178.72.185.229` → `port0` `192.168.1.1`):**
   - `DNAT-app1-HTTP`: публикация `80/TCP` с `lib.network("IP-UGW-Wan")` (`192.168.1.1`, `178.72.185.229`) на `10.10.20.11`.
   - `DNAT-app2-Whoami`: публикация `8081/TCP` с `lib.network("IP-UGW-Wan")` на `10.10.20.12`.
   - `SNAT-DMZ-to-WAN`: выход хостов `DMZ` в Интернет через интерфейс `Wan` (masquerade `nat`).
   - Порт `10443/TCP` Веб-портала (SSH Bastion) в DNAT не участвует и обслуживается самим шлюзом.

## Применение конфигурации

```bash
chmod +x scripts/apply-ugw.sh

export UGW_PUBLIC_IP="<белый_IP_шлюза>"
export UGW_SSH_HOST="<IP_для_SSH_2200>"   # по умолчанию равен UGW_PUBLIC_IP

# Предпросмотр команд без отправки на шлюз
./scripts/apply-ugw.sh --dry-run

# Применение правил МЭ и NAT/DNAT (идемпотентно, со сравнением diff до/после)
./scripts/apply-ugw.sh scripts/ugw-firewall.txt

# Финальное закрытие портов 8001 и 2200 на внешней зоне Wan
./scripts/apply-ugw.sh --harden scripts/ugw-firewall.txt
```

При необходимости привязки интерфейсов `port1` (`DMZ`) и `port2` (`MGMT`) через CLI (если ещё не настроены в Selectel):
```text
set network interface adapter port1 ip-addresses [ 10.10.20.1/24 ] enabled on zone "DMZ"
set network interface adapter port2 ip-addresses [ 10.10.30.1/24 ] enabled on zone "MGMT"
```
