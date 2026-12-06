#!/bin/bash

# Coalesce múltiplos eventos simultâneos do udev (mantém no máximo 1 em execução + 1 na fila)
exec 8>/run/asus-auto-power-wait.lock
flock -n 8 || exit 0
exec 9>/run/asus-auto-power.lock
flock 9
flock -u 8

# Debounce para estabilizar leitura de sysfs e ignorar picos/quedas momentâneas
sleep 2

STATUS_BATERIA=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null)
FONTE_240="ADP0"
FONTE_USBC="ucsi-source-psy-USBC000:001"
DGPU_POWER_CTL="/sys/bus/pci/devices/0000:03:00.0/power/control"
PPT_APU_DIR="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_apu_sppt"
PPT_PLAT_DIR="/sys/class/firmware-attributes/asus-armoury/attributes/ppt_platform_sppt"
NOTIF_ID_FILE="/run/asus-auto-power-notif.id"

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

get_active_user() {
    local user
    user=$(who | awk '$1 != "gdm" && $1 != "gdm-greeter" && $0 ~ /(:0|\(wayland\))/ {print $1; exit}')
    [ -z "$user" ] && user=$(loginctl list-sessions --no-legend 2>/dev/null | awk '$3 != "gdm" && $3 != "gdm-greeter" && $3 != "root" {print $3; exit}')
    echo "$user"
}

run_in_user_session() {
    local user user_id bus_path
    user=$(get_active_user)
    [ -z "$user" ] && return 0
    user_id=$(id -u "$user" 2>/dev/null)
    bus_path="/run/user/$user_id/bus"
    [ -z "$user_id" ] || [ ! -S "$bus_path" ] && return 0

    sudo -u "$user" DBUS_SESSION_BUS_ADDRESS="unix:path=$bus_path" "$@" 2>/dev/null || true
}

send_profile_notification() {
    local icon="$1"
    local title="$2"
    local body="$3"
    local replace_args=()
    local prev_id new_id

    command -v notify-send >/dev/null 2>&1 || return 0

    if [ -r "$NOTIF_ID_FILE" ]; then
        prev_id=$(cat "$NOTIF_ID_FILE" 2>/dev/null)
        if [[ "$prev_id" =~ ^[0-9]+$ ]]; then
            replace_args=(-r "$prev_id")
        fi
    fi

    new_id=$(run_in_user_session notify-send -p -e \
        "${replace_args[@]}" \
        -a "ASUS Power Profile" \
        -i "$icon" \
        "$title" "$body")

    if [[ "$new_id" =~ ^[0-9]+$ ]]; then
        echo "$new_id" > "$NOTIF_ID_FILE"
    fi
}

NOVO_PERFIL=""
NOVO_SYS_PERFIL=""
NOVO_PPD_PERFIL=""
NOVO_DGPU_PM="auto"
NOVO_PPT_APU=""
NOVO_PPT_PLAT=""
NOTIF_ICON=""
NOTIF_TITLE=""
NOTIF_BODY=""

if [ "$STATUS_BATERIA" == "Discharging" ]; then
    NOVO_PERFIL="Quiet"
    NOVO_SYS_PERFIL="powersave"
    NOVO_PPD_PERFIL="power-saver"
    NOVO_DGPU_PM="auto"
    NOVO_PPT_APU="25"
    NOVO_PPT_PLAT="45"
    NOTIF_ICON="power-profile-power-saver-symbolic"
    NOTIF_TITLE="Perfil Quiet (Bateria)"
    NOTIF_BODY="Modo econômico ativo • PPT: 25W / 45W • Fans máx. 80%"

    run_in_user_session gsettings set org.gnome.settings-daemon.plugins.power idle-dim false
    run_in_user_session gsettings set org.gnome.desktop.session idle-delay 0
else
    # Checa o USB-C PRIMEIRO
    if [ "$(cat /sys/class/power_supply/$FONTE_USBC/online 2>/dev/null)" == "1" ]; then
        NOVO_PERFIL="Balanced"
        NOVO_SYS_PERFIL="balanced"
        NOVO_PPD_PERFIL="balanced"
        NOVO_DGPU_PM="auto"
        NOVO_PPT_APU="25"
        NOVO_PPT_PLAT="45"
        NOTIF_ICON="power-profile-balanced-symbolic"
        NOTIF_TITLE="Perfil Balanced (USB-C)"
        NOTIF_BODY="Modo balanceado ativo • PPT: 25W / 45W • Fans máx. 80%"
    elif [ "$(cat /sys/class/power_supply/$FONTE_240/online 2>/dev/null)" == "1" ]; then
        NOVO_PERFIL="Performance"
        NOVO_SYS_PERFIL="laptop-performance"
        NOVO_PPD_PERFIL="performance"
        NOVO_DGPU_PM="auto"
        NOVO_PPT_APU="45"
        NOVO_PPT_PLAT="120"
        NOTIF_ICON="power-profile-performance-symbolic"
        NOTIF_TITLE="Perfil Performance (Fonte 240W)"
        NOTIF_BODY="Performance máxima • PPT: 45W / 120W • Fans até 100%"
    fi
fi

PERFIL_SYS_ATUAL=$(cat /etc/tuned/active_profile 2>/dev/null)
TROCOU_PERFIL=0

if [ -n "$NOVO_PERFIL" ]; then
    if [ "$PERFIL_SYS_ATUAL" != "$NOVO_SYS_PERFIL" ]; then
        # Troca via tuned-ppd (sincroniza GNOME, tuned e platform_profile sem brigar)
        if ! busctl set-property net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile s "$NOVO_PPD_PERFIL" 2>/dev/null; then
            asusctl profile set "$NOVO_PERFIL"
            tuned-adm profile "$NOVO_SYS_PERFIL"
        fi
        TROCOU_PERFIL=1
    fi

    if [ -w "$DGPU_POWER_CTL" ]; then
        echo "$NOVO_DGPU_PM" > "$DGPU_POWER_CTL"
    fi

    # Aplica limites de potência DEPOIS de trocar o perfil (pois a BIOS reseta ao trocar)
    sleep 0.5
    apply_ppt_limit "$PPT_APU_DIR" "$NOVO_PPT_APU"
    apply_ppt_limit "$PPT_PLAT_DIR" "$NOVO_PPT_PLAT"

    if [ "$TROCOU_PERFIL" -eq 1 ]; then
        send_profile_notification "$NOTIF_ICON" "$NOTIF_TITLE" "$NOTIF_BODY"
    fi
fi
