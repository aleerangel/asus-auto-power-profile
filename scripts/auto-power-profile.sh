#!/bin/bash

# Debounce para ignorar picos/quedas momentâneas de energia
sleep 2

STATUS_BATERIA=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null)
FONTE_240="ADP0"
FONTE_USBC="ucsi-source-psy-USBC000:001"
DGPU_POWER_CTL="/sys/bus/pci/devices/0000:03:00.0/power/control"
PPT_APU="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_apu_sppt/current_value"
PPT_PLAT="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_platform_sppt/current_value"

NOVO_PERFIL=""
NOVO_SYS_PERFIL=""
NOVO_PPD_PERFIL=""
NOVO_DGPU_PM="auto"
NOVO_PPT_APU=""
NOVO_PPT_PLAT=""

if [ "$STATUS_BATERIA" == "Discharging" ]; then
    NOVO_PERFIL="Quiet"
    NOVO_SYS_PERFIL="powersave"
    NOVO_PPD_PERFIL="power-saver"
    NOVO_DGPU_PM="auto"
    NOVO_PPT_APU="25"
    NOVO_PPT_PLAT="45"

    USUARIO_ATIVO=$(who | awk '$0 ~ /(:0|\(wayland\))/ {print $1; exit}')
    [ -z "$USUARIO_ATIVO" ] && USUARIO_ATIVO=$(loginctl list-sessions --no-legend | awk '{print $3}' | head -n 1)
    USER_ID=$(id -u "$USUARIO_ATIVO" 2>/dev/null)

    if [ -n "$USER_ID" ]; then
        sudo -u "$USUARIO_ATIVO" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$USER_ID/bus" \
            gsettings set org.gnome.settings-daemon.plugins.power idle-dim false
        sudo -u "$USUARIO_ATIVO" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$USER_ID/bus" \
            gsettings set org.gnome.desktop.session idle-delay 300
    fi
else
    # Checa o USB-C PRIMEIRO
    if [ "$(cat /sys/class/power_supply/$FONTE_USBC/online 2>/dev/null)" == "1" ]; then
        NOVO_PERFIL="Balanced"
        NOVO_SYS_PERFIL="balanced"
        NOVO_PPD_PERFIL="balanced"
        NOVO_DGPU_PM="auto"
        NOVO_PPT_APU="20"
        NOVO_PPT_PLAT="35"
    elif [ "$(cat /sys/class/power_supply/$FONTE_240/online 2>/dev/null)" == "1" ]; then
        NOVO_PERFIL="Performance"
        NOVO_SYS_PERFIL="laptop-performance"
        NOVO_PPD_PERFIL="performance"
        NOVO_DGPU_PM="auto"
        NOVO_PPT_APU="45"
        NOVO_PPT_PLAT="120"
    fi
fi

PERFIL_SYS_ATUAL=$(cat /etc/tuned/active_profile 2>/dev/null)

if [ -n "$NOVO_PERFIL" ]; then
    if [ "$PERFIL_SYS_ATUAL" != "$NOVO_SYS_PERFIL" ]; then
        # Troca via tuned-ppd (sincroniza GNOME, tuned e platform_profile sem brigar)
        if ! busctl set-property net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile s "$NOVO_PPD_PERFIL" 2>/dev/null; then
            asusctl profile set "$NOVO_PERFIL"
            tuned-adm profile "$NOVO_SYS_PERFIL"
        fi
    fi

    if [ -w "$DGPU_POWER_CTL" ]; then
        echo "$NOVO_DGPU_PM" > "$DGPU_POWER_CTL"
    fi

    # Aplica limites de potência DEPOIS de trocar o perfil (pois a BIOS reseta ao trocar)
    sleep 0.5
    if [ -n "$NOVO_PPT_APU" ] && [ -w "$PPT_APU" ]; then
        echo "$NOVO_PPT_APU" > "$PPT_APU"
    fi
    if [ -n "$NOVO_PPT_PLAT" ] && [ -w "$PPT_PLAT" ]; then
        echo "$NOVO_PPT_PLAT" > "$PPT_PLAT"
    fi
fi
