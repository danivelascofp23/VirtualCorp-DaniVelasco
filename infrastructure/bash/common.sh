#!/usr/bin/env bash

VBOXMANAGE_BIN="${VBOXMANAGE_BIN:-$(command -v VBoxManage 2>/dev/null || command -v vboxmanage 2>/dev/null || true)}"
if [ -z "$VBOXMANAGE_BIN" ]; then
    echo "Error: VBoxManage no està instal·lat o no es troba al PATH del sistema." >&2
    exit 1
fi

VBOX_ROOT_GROUP="${VBOX_ROOT_GROUP:-/VirtualCorp}"
VM_ROUTERS_GROUP="${VM_ROUTERS_GROUP:-$VBOX_ROOT_GROUP/Routers}"
VM_TEMPLATES_GROUP="${VM_TEMPLATES_GROUP:-$VBOX_ROOT_GROUP/templates}"


ROUTEROS_VERSION="${ROUTEROS_VERSION:-7.21.4}"
ROUTEROS_VDI_FILENAME="${ROUTEROS_VDI_FILENAME:-chr-${ROUTEROS_VERSION}.vdi}"
URL="${ROUTEROS_URL:-https://download.mikrotik.com/routeros/${ROUTEROS_VERSION}/${ROUTEROS_VDI_FILENAME}.zip}"

ROUTER_MEMORY=256
ROUTER_CPU=1

COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "$COMMON_DIR/../.." && pwd)}"
ARTIFACTS_DIR="${ARTIFACTS_DIR:-${PROJECT_ROOT}/artifacts/images/chr}"
CONFIGS_DIR="${CONFIGS_DIR:-${PROJECT_ROOT}/configs}"
SSH_PUBLIC_KEY_DIR="${SSH_PUBLIC_KEY_DIR:-${CONFIGS_DIR}/ssh}"
SSH_PRIVATE_KEY_DIR="${SSH_PRIVATE_KEY_DIR:-${HOME}/.ssh}"
ROUTEROS_VDI_PATH="${ROUTEROS_VDI_PATH:-${ARTIFACTS_DIR}/${ROUTEROS_VDI_FILENAME}}"

VM_NAME="routeros_template"
BOX_NAME="${ROUTEROS_BOX_NAME:-routeros-base}"
BOX_FILE="${ROUTEROS_BOX_FILE:-${ARTIFACTS_DIR}/${BOX_NAME}.box}"

SSH_PORT=2222
SSH_USER=sysadmin

# Contrasenya de l'usuari sysadmin de RouterOS. No es versiona: s'ha de definir
# a .env (ignorat per Git) o com a variable d'entorn. L'accés habitual és per clau.
ROUTER_SYSADMIN_PASSWORD="${ROUTER_SYSADMIN_PASSWORD:-}"

# ---------------------------------------------------------------------------
# Activitat 2: templates Debian, equips i pve01
# ---------------------------------------------------------------------------
# Versions fixades de les ISO (Debian i Proxmox VE): configs/versions.conf
VERSIONS_FILE="${VERSIONS_FILE:-${CONFIGS_DIR}/versions.conf}"
if [ -f "$VERSIONS_FILE" ]; then
    # shellcheck source=../../configs/versions.conf
    source "$VERSIONS_FILE"
fi

# Delegació 28: rang 10.28.0.0/16 i dominis <nom_delegació>.lan / .com
DELEGATION_ID="${DELEGATION_ID:-28}"
DELEGATION_NAME="${DELEGATION_NAME:-danivelascofp23}"
VCORP_DOMAIN="${VCORP_DOMAIN:-${DELEGATION_NAME}.lan}"
VCORP_TIMEZONE="${VCORP_TIMEZONE:-Europe/Madrid}"
VCORP_LOCALE="${VCORP_LOCALE:-es_ES.UTF-8}"
VCORP_KEYMAP="${VCORP_KEYMAP:-es}"

# Pla d'adreçament i inventari d'equips (font única de deploy_equipment)
ADDRESS_PLAN="${ADDRESS_PLAN:-${CONFIGS_DIR}/address-plan.tsv}"

# Imatges descarregades i fitxers generats (ignorats per Git)
ISO_DIR="${ISO_DIR:-${PROJECT_ROOT}/artifacts/images/iso}"
BUILD_DIR="${BUILD_DIR:-${PROJECT_ROOT}/artifacts/build}"
EVIDENCE_DIR_ACT2="${EVIDENCE_DIR_ACT2:-${PROJECT_ROOT}/docs/evidencies/activitat-02}"

# Grups de VirtualBox dels equips
VM_SERVERS_GROUP="${VM_SERVERS_GROUP:-$VBOX_ROOT_GROUP/Servers}"
VM_PRINTERS_GROUP="${VM_PRINTERS_GROUP:-$VBOX_ROOT_GROUP/Printers}"
VM_DESKTOPS_GROUP="${VM_DESKTOPS_GROUP:-$VBOX_ROOT_GROUP/Desktops}"

# Templates Debian (el nom inclou la versió major: una actualització de versió
# crea templates nous sense trepitjar els que fan servir els clons existents)
TPL_SERVER_NAME="${TPL_SERVER_NAME:-tpl-debian13-server}"
TPL_DESKTOP_NAME="${TPL_DESKTOP_NAME:-tpl-debian13-desktop}"
TPL_SNAPSHOT_NAME="${TPL_SNAPSHOT_NAME:-base}"
TPL_SERVER_DISK_GB="${TPL_SERVER_DISK_GB:-20}"
TPL_DESKTOP_DISK_GB="${TPL_DESKTOP_DISK_GB:-25}"
# Ports locals (127.0.0.1) per arribar per SSH als templates mentre es construeixen
TPL_SERVER_SSH_PORT="${TPL_SERVER_SSH_PORT:-2290}"
TPL_DESKTOP_SSH_PORT="${TPL_DESKTOP_SSH_PORT:-2291}"
# Contrasenya de consola de sysadmin als templates Debian (SSH només amb clau).
# Només a .env, mai al repositori.
DEBIAN_SYSADMIN_PASSWORD="${DEBIAN_SYSADMIN_PASSWORD:-}"

# pve01 (Proxmox VE): recursos i accés
PVE_NAME="${PVE_NAME:-pve01}"
PVE_DISK_GB="${PVE_DISK_GB:-64}"
PVE_GATEWAY="${PVE_GATEWAY:-10.${DELEGATION_ID}.0.129}"
# DNS provisional fins que dns01 (10.xx.0.137) estigui desplegat.
PVE_DNS="${PVE_DNS:-1.1.1.1}"
PVE_ROOT_PASSWORD="${PVE_ROOT_PASSWORD:-}"
# Salt fins a la xarxa interna: mikrotik0 és l'únic equip amb NAT.
JUMP_HOST="${JUMP_HOST:-127.0.0.1}"
JUMP_PORT="${JUMP_PORT:-2200}"

AUDIT_PRIVATE_KEY_FILE="${SSH_PRIVATE_KEY_DIR}/vcorp_auditor"
AUDIT_PUB_KEY_FILE="${SSH_PUBLIC_KEY_DIR}/vcorp_auditor.pub"
SYSADMIN_PRIVATE_KEY_FILE="${SSH_PRIVATE_KEY_DIR}/vcorp_sysadmin"
SYSADMIN_PUB_KEY_FILE="${SSH_PUBLIC_KEY_DIR}/vcorp_sysadmin.pub"

# Colors ANSI
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${BLUE}[INFO]${NC} $*"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $*"
}

log_ok() {
    echo -e "${GREEN}[ OK ]${NC} $*"
}

log_err() {
    echo -e "${RED}[ERROR]${NC} $*" >&2
}

# Àlies: diversos scripts criden log_error, que abans no existia i fallava amb
# "command not found" just quan calia mostrar un error.
log_error() {
    log_err "$@"
}

wait_ssh() {
    local ip="${1:-127.0.0.1}"
    local port="${2:-22}"
    local max_wait="${3:-60}"
    local elapsed=0
    local interval=5

    log_info "Esperant servei SSH a ${ip}:${port} (màx ${max_wait}s)..."

    while [ "$elapsed" -lt "$max_wait" ]; do
        # ssh-keyscan valida que el dimoni SSH estigui actiu i responent
        if ssh-keyscan -p "$port" "$ip" >/dev/null 2>&1; then
            log_info "SSH disponible a ${ip}:${port}!"
            return 0
        fi

        sleep "$interval"
        elapsed=$((elapsed + interval))
    done

    log_error "Timeout: SSH no disponible a ${ip}:${port} després de ${max_wait}s."
    return 1
}
