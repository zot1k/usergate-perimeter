#!/usr/bin/env bash
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Запустите от root"; exit 1; }

OPS_PUBKEY="${OPS_PUBKEY:?Укажите открытый SSH-ключ администратора}"

echo "[1/3] Создание сервисного пользователя ops..."
id ops >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo ops
install -d -m 700 -o ops -g ops /home/ops/.ssh
grep -qxF "$OPS_PUBKEY" /home/ops/.ssh/authorized_keys 2>/dev/null \
  || echo "$OPS_PUBKEY" >> /home/ops/.ssh/authorized_keys
chown ops:ops /home/ops/.ssh/authorized_keys
chmod 600 /home/ops/.ssh/authorized_keys

echo "[2/3] Харденинг sshd..."
cat > /etc/ssh/sshd_config.d/99-lab.conf <<'EOF'
PasswordAuthentication no
PermitRootLogin no
AllowUsers ops
LogLevel VERBOSE
EOF

sshd -t
systemctl reload ssh || systemctl restart ssh

echo "[3/3] Готово! Вход по паролю и root отключены."
