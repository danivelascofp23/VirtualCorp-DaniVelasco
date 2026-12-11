#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Esborra els equips o els templates de l'activitat 2
# =============================================================================
#   --equipment  Esborra les VM de configs/address-plan.tsv (clons i pve01).
#   --templates  Esborra els dos templates Debian. VirtualBox no ho permet
#                mentre en quedin clons enllaçats: esborreu abans els equips.
# Només actua sobre aquestes VM, pel seu nom: no toca els routers ni cap altra VM.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"
source "$SCRIPT_DIR/vm_lib.sh"

delete_vm() {
    local name="$1"
    if ! vm_exists "$name"; then
        log_info "$name: no existeix."
        return 0
    fi
    if vm_is_running "$name"; then
        vbox controlvm "$name" poweroff >/dev/null 2>&1 || true
        wait_vm_poweroff "$name" 60 || true
    fi
    vbox unregistervm "$name" --delete
    log_ok "$name: esborrada."
}

case "${1:-}" in
    --equipment)
        while IFS=$'\t' read -r hostname _; do
            delete_vm "$hostname"
        done < <(address_plan_rows)
        ;;
    --templates)
        delete_vm "$TPL_SERVER_NAME"
        delete_vm "$TPL_DESKTOP_NAME"
        ;;
    *)
        echo "Ús: $0 --equipment | --templates" >&2
        exit 1
        ;;
esac
