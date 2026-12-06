# ⚡ ASUS Auto Power Profile

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![OS: Fedora Linux](https://img.shields.io/badge/OS-Fedora%20Linux-51A2DA?logo=fedora&logoColor=white)](https://fedoraproject.org/)
[![Shell: Bash](https://img.shields.io/badge/Shell-Bash-4EAA25?logo=gnubash&logoColor=white)](scripts/auto-power-profile.sh)
[![Hardware: ASUS TUF A16](https://img.shields.io/badge/Hardware-ASUS%20TUF%20A16%20(AMD)-FF6600)](https://www.asus.com/)

Automação inteligente de perfis de energia, limites de potência (PPT) e gerenciamento de GPU dedicada para notebooks **ASUS com AMD Ryzen** no Linux (testado no **ASUS TUF Gaming A16 FA617XS** com **Fedora Linux**).

O sistema detecta automaticamente a fonte de energia conectada (**Bateria**, **Carregador USB-C** ou **Fonte Dedicada 240W**) no boot e em tempo real via `udev`, sincronizando **GNOME Power Profiles (`tuned-ppd`)**, **TuneD**, **`asusctl`** e os atributos **`asus-armoury`** do kernel sem conflitos entre daemons.

---

## ✨ Funcionalidades

- **Troca automática por fonte de energia**:
  - **Bateria (`Discharging`)**: ativa modo silencioso/econômico e impede que a tela escureça ou apague por inatividade no GNOME (`idle-dim=false`, `idle-delay=0`).
  - **USB-C (`ucsi-source-psy-USBC000:001`)**: ativa modo balanceado com limites de PPT reduzidos, ideal para carregadores USB-C de menor potência.
  - **Fonte 240W (`ADP0`)**: libera performance máxima com perfil customizado do TuneD (`laptop-performance`) e PPT estendido.
- **Zero conflito entre GNOME, TuneD e `asusd`**: realiza a troca via D-Bus (`net.hadess.PowerProfiles` / `tuned-ppd`), mantendo a interface do GNOME, o TuneD e o `platform_profile` sincronizados (com fallback automático para `asusctl` + `tuned-adm`).
- **Ajuste de PPT pós-troca**: aplica `ppt_apu_sppt` e `ppt_platform_sppt` via `asus-armoury` **após** a mudança de perfil (com pequeno delay de `0.5s`), evitando que a BIOS sobrescreva os valores.
- **Gerenciamento de dGPU**: garante `power/control = auto` na GPU dedicada (`0000:03:00.0`) para permitir runtime PM.
- **Debounce e lock integrados**: aguarda `2s` e serializa execuções via `flock` para ignorar oscilações momentâneas ou eventos duplicados do `udev`.
- **Notificações no desktop**: exibe notificação nativa no GNOME (`notify-send`) sempre que o perfil realmente muda, informando a fonte detectada, os limites de PPT e o teto das fans.
- **Perfil TuneD customizado (`laptop-performance`)**: configurado para notebooks AMD com `governor=powersave`, `energy_performance_preference=performance` e `boost=1`, entregando máxima performance sob demanda sem travar os clocks em idle.

---

## 📊 Matriz de Perfis

| Fonte de Energia | Perfil `asusctl` | Perfil TuneD | Perfil PPD (GNOME) | `ppt_apu_sppt` | `ppt_platform_sppt` |
| :--- | :--- | :--- | :--- | :---: | :---: |
| **Bateria** (`BAT0 = Discharging`) | `Quiet` | `powersave` | `power-saver` | `25W` | `45W` |
| **USB-C** (`USBC000:001 = 1`) | `Balanced` | `balanced` | `balanced` | `25W` | `45W` |
| **Fonte 240W** (`ADP0 = 1`) | `Performance` | `laptop-performance` | `performance` | `45W` | `120W` |

> **Nota**: em todos os perfis a dGPU é mantida em `power/control = auto` (runtime PM). Na bateria, o script também ajusta via `gsettings` na sessão ativa do usuário (`idle-dim false` e `idle-delay 0`) para evitar que a tela apague por inatividade.

---

## 🌀 Curva de Fans (`asusd` / `asusctl`)

Quando o script troca o perfil de energia (`Quiet`, `Balanced` ou `Performance`), o `asusd` aplica automaticamente a curva de ventoinhas (**CPU** e **GPU**) correspondente configurada em `/etc/asusd/fan_curves.ron` (todas habilitadas com `enabled: true`):

![Curvas de Ventoinha por Perfil](assets/fan-curves.png)

| Perfil | Temperaturas (°C) | PWM (0–255) | Comportamento |
| :--- | :--- | :--- | :--- |
| **`Quiet`** (Bateria) | `45, 52, 58, 64, 70, 76, 82, 88` | `0, 15, 30, 55, 85, 125, 175, 204` | Fanless (`0`) até 45 °C e rampa silenciosa limitada a ~80% (`204`) |
| **`Balanced`** (USB-C) | `40, 50, 58, 64, 70, 76, 82, 88` | `25, 40, 65, 95, 130, 165, 190, 204` | Rotação suave a partir de 40 °C, limitada a ~80% (`204`) |
| **`Performance`** (Fonte 240W) | `40, 48, 54, 60, 64, 68, 75, 85` | `128, 155, 185, 215, 238, 255, 255, 255` | Inicia em ~50% (`128`) aos 40 °C e atinge 100% (`255`) a partir de 68 °C |

### Comandos úteis para gerenciar as curvas

```bash
# Ver quais perfis estão com curva de fan habilitada
asusctl fan-curve --get-enabled

# Inspecionar a curva de um perfil específico (Quiet, Balanced ou Performance)
asusctl fan-curve --mod-profile Performance

# Exemplo: ajustar manualmente a curva da CPU no perfil Balanced (valores em % ou 0-255)
asusctl fan-curve --mod-profile Balanced --fan cpu --data "40c:10%,50c:16%,58c:25%,64c:37%,70c:51%,76c:65%,82c:75%,88c:80%"
```

---

## 🔄 Arquitetura e Fluxo

```mermaid
flowchart TD
    A["Boot (systemd)<br/>asus-auto-power.service"] --> C["/usr/local/bin/auto-power-profile.sh"]
    B["Evento de energia (udev)<br/>99-asus-power.rules"] -->|"systemd-run --no-block"| C
    C --> D["Debounce (sleep 2)"]
    D --> E{"BAT0 == Discharging?"}
    E -- Sim --> F["Quiet / powersave / power-saver<br/>PPT: 25W / 45W + gsettings"]
    E -- Não --> G{"USB-C online == 1?"}
    G -- Sim --> H["Balanced / balanced / balanced<br/>PPT: 25W / 45W"]
    G -- Não --> I{"ADP0 (240W) online == 1?"}
    I -- Sim --> J["Performance / laptop-performance / performance<br/>PPT: 45W / 120W"]
    F & H & J --> K["busctl -> tuned-ppd<br/>(fallback: asusctl + tuned-adm)"]
    K --> L["dGPU power/control = auto"]
    L --> M["sleep 0.5 + aplica PPT via asus-armoury"]
```

---

## 📁 Estrutura do Repositório

```text
asus-auto-power-profile/
├── assets/
│   └── fan-curves.png                           # Gráfico comparativo das curvas de fan por perfil
├── asusd/
│   └── fan_curves.ron                           # Curvas de ventoinhas (Quiet, Balanced e Performance)
├── scripts/
│   └── auto-power-profile.sh                    # Script principal de detecção e aplicação de perfis
├── systemd/
│   └── asus-auto-power.service                  # Serviço oneshot para aplicar o perfil no boot
├── udev/
│   └── 99-asus-power.rules                      # Regra udev para eventos de power_supply
├── tuned/
│   ├── ppd.conf                                 # Mapeamento tuned-ppd (performance -> laptop-performance)
│   └── profiles/
│       └── laptop-performance/
│           └── tuned.conf                       # Perfil TuneD otimizado para AMD laptops
├── install.sh                                   # Instalador automatizado
├── uninstall.sh                                 # Desinstalador (restaura backup do ppd.conf)
├── LICENSE                                      # Licença MIT
└── README.md
```

---

## 📋 Pré-requisitos

- **Sistema**: Linux com `systemd`, `udev` e `bash`.
- **Pacotes/Serviços**:
  - `tuned` e `tuned-ppd` (substituto moderno do `power-profiles-daemon` no Fedora)
  - `asusctl` (`asusd`)
  - Módulo de kernel `asus-armoury` (para controle de `ppt_apu_sppt` e `ppt_platform_sppt`)
  - `libnotify` (`notify-send`, opcional — para notificações visuais ao trocar de perfil)

---

## 🚀 Instalação

1. Clone o repositório e entre no diretório:

```bash
git clone https://github.com/aleerangel/asus-auto-power-profile.git
cd asus-auto-power-profile
```

2. Torne os scripts executáveis e rode o instalador como `root`:

```bash
chmod +x install.sh uninstall.sh scripts/auto-power-profile.sh
sudo ./install.sh
```

O instalador irá:
- Copiar `auto-power-profile.sh` para `/usr/local/bin/`
- Instalar o perfil `laptop-performance` em `/etc/tuned/profiles/laptop-performance/`
- Fazer backup do `/etc/tuned/ppd.conf` existente (como `ppd.conf.bak`) e aplicar a nova configuração
- Fazer backup de `/etc/asusd/fan_curves.ron` (como `fan_curves.ron.bak`) e aplicar as curvas de ventoinhas
- Instalar a regra `udev` e o serviço `systemd`, recarregando ambos e habilitando `asus-auto-power.service`

---

## 🔧 Personalização para Outros Modelos

Caso utilize outro notebook ASUS, verifique se os caminhos em `/sys` correspondem ao seu hardware antes de instalar:

```bash
# Listar fontes de energia disponíveis (ADP0, USB-C, BAT0, etc.)
ls /sys/class/power_supply/

# Verificar o endereço PCI da sua GPU dedicada (dGPU)
lspci | grep -E "VGA|3D|Display"

# Verificar suporte ao asus-armoury
ls /sys/class/firmware-attributes/asus-armoury/attributes/
```

Se algum nome ou endereço for diferente, atualize as variáveis no início de [`scripts/auto-power-profile.sh`](scripts/auto-power-profile.sh):

```bash
FONTE_240="ADP0"
FONTE_USBC="ucsi-source-psy-USBC000:001"
DGPU_POWER_CTL="/sys/bus/pci/devices/0000:03:00.0/power/control"
```

---

## 🛠️ Verificação e Troubleshooting

- **Testar execução manual**:
  ```bash
  sudo /usr/local/bin/auto-power-profile.sh
  ```
- **Ver perfil ativo no TuneD e PPD**:
  ```bash
  cat /etc/tuned/active_profile
  tuned-adm active
  ```
- **Ver logs do serviço no boot e execuções via `systemd-run`**:
  ```bash
  journalctl -u asus-auto-power.service -b
  ```
- **Conferir limites de PPT aplicados**:
  ```bash
  cat /sys/class/firmware-attributes/asus-armoury/attributes/ppt_apu_sppt/current_value
  cat /sys/class/firmware-attributes/asus-armoury/attributes/ppt_platform_sppt/current_value
  ```

---

## 🗑️ Desinstalação

```bash
sudo ./uninstall.sh
```

O script desabilita o serviço, remove os arquivos instalados e restaura automaticamente `/etc/tuned/ppd.conf.bak` (caso exista).

---

## 📄 Licença

Distribuído sob a licença **MIT**. Veja [LICENSE](LICENSE) para mais detalhes.
