#!/bin/bash
set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "Execute este script como root (ex.: sudo ./uninstall.sh)"
    exit 1
fi

echo ">>> Desabilitando serviço asus-auto-power.service..."
systemctl disable --now asus-auto-power.service 2>/dev/null || true

echo ">>> Removendo arquivos instalados..."
rm -f /etc/systemd/system/asus-auto-power.service
rm -f /etc/udev/rules.d/99-asus-power.rules
rm -f /usr/local/bin/auto-power-profile.sh
rm -rf /etc/tuned/profiles/laptop-performance

if [ -f /etc/tuned/ppd.conf.bak ]; then
    echo ">>> Restaurando backup de /etc/tuned/ppd.conf..."
    mv /etc/tuned/ppd.conf.bak /etc/tuned/ppd.conf
fi

if [ -f /etc/asusd/fan_curves.ron.bak ]; then
    echo ">>> Restaurando backup de /etc/asusd/fan_curves.ron..."
    WAS_ASUSD_ACTIVE=0
    if systemctl is-active --quiet asusd.service; then
        WAS_ASUSD_ACTIVE=1
        systemctl stop asusd.service
    fi
    mv /etc/asusd/fan_curves.ron.bak /etc/asusd/fan_curves.ron
    if [ "$WAS_ASUSD_ACTIVE" -eq 1 ]; then
        systemctl start asusd.service
    fi
fi

echo ">>> Recarregando udev e systemd..."
udevadm control --reload-rules
systemctl daemon-reload

if systemctl is-active --quiet tuned-ppd.service; then
    systemctl restart tuned-ppd.service
fi

echo ">>> Desinstalação concluída!"
