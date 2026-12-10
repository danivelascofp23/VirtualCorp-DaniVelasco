#!/usr/bin/env bash

set -euo pipefail

###############################################################################
# Configuració
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "${SCRIPT_DIR}/../../../" && pwd)}"

PUBLIC_KEY_DIR="${SSH_PUBLIC_KEY_DIR:-${CONFIGS_DIR:-${PROJECT_ROOT}/configs}/ssh}"
PRIVATE_KEY_DIR="${SSH_PRIVATE_KEY_DIR:-${HOME}/.ssh}"

FORCE=false

###############################################################################
# Funcions
###############################################################################

usage() {
    cat <<EOF
VirtualCorp SSH Key Generator

Genera les claus SSH personals del laboratori VirtualCorp:
  - vcorp_sysadmin
  - vcorp_mikrotik

La clau del professor (configs/ssh/vcorp_auditor.pub) NO es genera:
es proporciona amb el repositori inicial i no s'ha de substituir.

Opcions:
  -f    Força regeneració (esborra claus existents)
  -h    Mostra ajuda

Exemples:
  $(basename "$0")
  $(basename "$0") -f
EOF
}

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
    echo -e "${RED}[ERROR]${NC} $*"
}

###############################################################################
# SEGURETAT: evitar secrets al repositori
###############################################################################

check_repo_for_private_keys() {
    log_info "Comprobando que no haya claves privadas en el repositorio..."

    local found=""

    # Buscar claves privadas por nombre, excluyendo las claves públicas.
    found=$(find "${PROJECT_ROOT}" -type f \
        \( -name "*.key" -o -name "*.pem" -o -name "id_*" \
        -o -name "vcorp_auditor" -o -name "sysadmin" \
        -o -name "vcorp_mikrotik" \) \
        ! -name "*.pub" 2>/dev/null || true)

    if [[ -n "${found}" ]]; then
        echo
        log_err "Se han detectado posibles claves privadas dentro del repositorio:"
        echo "${found}"
        echo
        log_err "No se generarán nuevas claves por seguridad."
        exit 1
    fi

    log_ok "No se han detectado claves privadas por nombre."
}

###############################################################################
# Generació de claus
###############################################################################

generate_key() {
    local key_name="$1"

    local private_key="${PRIVATE_KEY_DIR}/${key_name}"
    local public_key_repo="${PUBLIC_KEY_DIR}/${key_name}.pub"

    if [[ -f "${private_key}" || -f "${private_key}.pub" ]]; then
        if [[ "${FORCE}" != "true" ]]; then
            log_warn "La clau '${key_name}' ja existeix. S'omet (usa -f per regenerar)."
            return
        fi

        log_warn "Regenerant '${key_name}' (FORÇAT)"

        rm -f \
            "${private_key}" \
            "${private_key}.pub" \
            "${public_key_repo}"
    fi

    log_info "Generant clau '${key_name}'..."

    ssh-keygen \
        -q \
        -t ed25519 \
        -a 100 \
        -N "" \
        -C "${key_name}@virtualcorp" \
        -f "${private_key}"

    cp "${private_key}.pub" "${public_key_repo}"

    chmod 600 "${private_key}"
    chmod 644 "${private_key}.pub"
    chmod 644 "${public_key_repo}"

    log_ok "Clau '${key_name}' creada"
}

generate_mikrotik_key() {
    # Mikrotik is not compatible with modern ssh keys $ algorithms
    # Generate a ssh pair key specific to Mikrotik
    local key_name=vcorp_mikrotik

    local private_key="${PRIVATE_KEY_DIR}/${key_name}"
    local public_key_repo="${PUBLIC_KEY_DIR}/${key_name}.pub"

    if [[ -f "${private_key}" || -f "${private_key}.pub" ]]; then
        if [[ "${FORCE}" != "true" ]]; then
            log_warn "La clau '${key_name}' ja existeix. S'omet (usa -f per regenerar)."
            return
        fi

        log_warn "Regenerant '${key_name}' (FORÇAT)"

        rm -f \
            "${private_key}" \
            "${private_key}.pub" \
            "${public_key_repo}"
    fi

    log_info "Generant clau '${key_name}'..."

    ssh-keygen \
        -q \
        -t rsa \
        -m pem \
        -b 2048 \
        -N "" \
        -C "${key_name}@virtualcorp" \
        -f "${private_key}"

    cp "${private_key}.pub" "${public_key_repo}"

    chmod 600 "${private_key}"
    chmod 644 "${private_key}.pub"
    chmod 644 "${public_key_repo}"

    log_ok "Clau '${key_name}' creada"
}



###############################################################################
# CLI
###############################################################################

while getopts ":fh" opt; do
    case "${opt}" in
        f)
            FORCE=true
            ;;
        h)
            usage
            exit 0
            ;;
        \?)
            log_err "Opció invàlida: -${OPTARG}"
            usage
            exit 1
            ;;
    esac
done

###############################################################################
# Execució
###############################################################################

if ! command -v ssh-keygen >/dev/null 2>&1; then
    log_err "ssh-keygen no està instal·lat"
    exit 1
fi

mkdir -p "${PRIVATE_KEY_DIR}"
mkdir -p "${PUBLIC_KEY_DIR}"

check_repo_for_private_keys

# vcorp_auditor.pub és la clau pública del professor: no es genera ni se sobreescriu.
generate_key "vcorp_sysadmin"
generate_mikrotik_key

###############################################################################
# Resum final
###############################################################################

cat <<EOF

==================================================
VirtualCorp SSH Keys generadas correctamente
==================================================

Claves privadas (LOCAL):
  ${PRIVATE_KEY_DIR}/vcorp_sysadmin
  ${PRIVATE_KEY_DIR}/vcorp_mikrotik

Claves públicas (REPO):
  ${PUBLIC_KEY_DIR}/vcorp_auditor.pub
  ${PUBLIC_KEY_DIR}/vcorp_sysadmin.pub
  ${PUBLIC_KEY_DIR}/vcorp_mikrotik.pub

Reglas de seguridad:
  - No subir nunca claves privadas a GitHub.
  - sysadmin: clave de administración del laboratorio.
  - vcorp_auditor.pub: clave pública del profesor (no se genera).
  - vcorp_mikrotik: clave específica para MikroTik.

==================================================
EOF
