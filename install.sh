#!/bin/bash
set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "Execute este script como root (ex.: sudo ./install.sh)"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo ">>> Instalando script principal em /usr/local/bin/auto-power-profile.sh..."
install -m 0755 "$SCRIPT_DIR/scripts/auto-power-profile.sh" /usr/local/bin/auto-power-profile.sh

echo ">>> Instalando perfil customizado do TuneD (laptop-performance)..."
mkdir -p /etc/tuned/profiles/laptop-performance
install -m 0644 "$SCRIPT_DIR/tuned/profiles/laptop-performance/tuned.conf" /etc/tuned/profiles/laptop-performance/tuned.conf

if [ -f /etc/tuned/ppd.conf ] && [ ! -f /etc/tuned/ppd.conf.bak ]; then
    echo ">>> Fazendo backup de /etc/tuned/ppd.conf em /etc/tuned/ppd.conf.bak..."
    cp /etc/tuned/ppd.conf /etc/tuned/ppd.conf.bak
fi

echo ">>> Instalando /etc/tuned/ppd.conf..."
install -m 0644 "$SCRIPT_DIR/tuned/ppd.conf" /etc/tuned/ppd.conf

if [ -d /etc/asusd ]; then
    if [ -f /etc/asusd/fan_curves.ron ] && [ ! -f /etc/asusd/fan_curves.ron.bak ]; then
        echo ">>> Fazendo backup de /etc/asusd/fan_curves.ron em /etc/asusd/fan_curves.ron.bak..."
        cp /etc/asusd/fan_curves.ron /etc/asusd/fan_curves.ron.bak
    fi

    echo ">>> Instalando curvas de fans em /etc/asusd/fan_curves.ron..."
    WAS_ASUSD_ACTIVE=0
    if systemctl is-active --quiet asusd.service; then
        WAS_ASUSD_ACTIVE=1
        systemctl stop asusd.service
    fi
    install -m 0644 "$SCRIPT_DIR/asusd/fan_curves.ron" /etc/asusd/fan_curves.ron
    if [ "$WAS_ASUSD_ACTIVE" -eq 1 ]; then
        systemctl start asusd.service
    fi
fi

echo ">>> Instalando regra udev em /etc/udev/rules.d/99-asus-power.rules..."
install -m 0644 "$SCRIPT_DIR/udev/99-asus-power.rules" /etc/udev/rules.d/99-asus-power.rules

echo ">>> Instalando serviço systemd em /etc/systemd/system/asus-auto-power.service..."
install -m 0644 "$SCRIPT_DIR/systemd/asus-auto-power.service" /etc/systemd/system/asus-auto-power.service

echo ">>> Recarregando udev e systemd..."
udevadm control --reload-rules
systemctl daemon-reload

if systemctl is-active --quiet tuned-ppd.service; then
    systemctl restart tuned-ppd.service
fi

systemctl enable asus-auto-power.service
systemctl start asus-auto-power.service

echo ">>> Instalação concluída com sucesso!"
