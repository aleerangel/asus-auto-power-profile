#!/bin/bash

# Debounce para ignorar picos/quedas momentâneas de energia
sleep 2

STATUS_BATERIA=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null)
FONTE_240="ADP0"
FONTE_USBC="ucsi-source-psy-USBC000:001"
DGPU_POWER_CTL="/sys/bus/pci/devices/0000:03:00.0/power/control"
PPT_APU_DIR="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_apu_sppt"
PPT_PLAT_DIR="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_platform_sppt"

apply_ppt_limit() {
    local attr_dir="$1"
    local target="$2"
    local val_file="$attr_dir/current_value"
    local min_file="$attr_dir/min_value"
    local max_file="$attr_dir/max_value"

    [ -z "$target" ] || [ ! -w "$val_file" ] && return 0

    if [ -r "$min_file" ]; then
        local min_val
        min_val=$(cat "$min_file" 2>/dev/null)
        if [ -n "$min_val" ] && [ "$target" -lt "$min_val" ] 2>/dev/null; then
            target="$min_val"
        fi
    fi

    if [ -r "$max_file" ]; then
        local max_val
        max_val=$(cat "$max_file" 2>/dev/null)
        if [ -n "$max_val" ] && [ "$target" -gt "$max_val" ] 2>/dev/null; then
            target="$max_val"
        fi
    fi

    echo "$target" > "$val_file" 2>/dev/null || true
}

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
            gsettings set org.gnome.desktop.session idle-delay 0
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
    apply_ppt_limit "$PPT_APU_DIR" "$NOVO_PPT_APU"
    apply_ppt_limit "$PPT_PLAT_DIR" "$NOVO_PPT_PLAT"
fi
