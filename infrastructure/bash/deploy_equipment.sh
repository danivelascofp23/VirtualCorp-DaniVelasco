#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Fase 2: desplegament dels equips (make deploy_equipment)
# =============================================================================
# Llegeix configs/address-plan.tsv i, per a cada equip:
#   - source=server|desktop: crea un clon ENLLAÇAT del template corresponent
#     (instantània "base"), hi aplica CPU, memòria, la xarxa interna i la MAC
#     del pla, i escriu el nom de màquina a l'etiqueta DMI que llegeix
#     vcorp-clone-init dins del clon.
#   - source=proxmox: instal·la pve01 des de la ISO de Proxmox VE (proxmox_lib.sh).
# Després arrenca cada clon una vegada, comprova per la consola sèrie que
# arriba a l'inici de sessió amb el seu nom de màquina i l'atura.
# pve01 queda engegat.
#
# Idempotent: els equips que ja existeixen no es tornen a clonar (se'ls
# torna a aplicar la configuració si estan aturats).
#
# Ús: deploy_equipment.sh [nom...]   (per defecte, tots els equips del pla)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"
source "$SCRIPT_DIR/vm_lib.sh"
source "$SCRIPT_DIR/proxmox_lib.sh"

BOOT_CHECK_TIMEOUT="${BOOT_CHECK_TIMEOUT:-240}"
BOOT_CHECK_PARALLEL="${BOOT_CHECK_PARALLEL:-4}"
DMI_HOSTNAME_KEY="VBoxInternal/Devices/pcbios/0/Config/DmiChassisAssetTag"

template_for() {
    case "$1" in
        server) echo "$TPL_SERVER_NAME" ;;
        desktop) echo "$TPL_DESKTOP_NAME" ;;
        *) return 1 ;;
    esac
}

# check_templates TIPUS...: comprova els templates que necessiten els equips demanats
check_templates() {
    local kind tpl ok=1
    for kind in $(printf '%s\n' "$@" | sort -u); do
        tpl="$(template_for "$kind")"
        if ! vm_exists "$tpl" || ! vm_has_snapshot "$tpl" "$TPL_SNAPSHOT_NAME"; then
            log_err "Falta el template '$tpl' amb la instantània '$TPL_SNAPSHOT_NAME'. Executeu abans: make create_templates"
            ok=0
        fi
    done
    [ "$ok" -eq 1 ]
}

# deploy_clone NOM TIPUS GRUP XARXA IPV4 MAC CPUS MEMÒRIA ROL
deploy_clone() {
    local name="$1" kind="$2" group="$3" network="$4" ipv4="$5" mac="$6" cpus="$7" memory="$8" role="$9"
    local tpl dir
    tpl="$(template_for "$kind")"

    if vm_exists "$name"; then
        if vm_is_running "$name"; then
            log_info "$name: ja existeix i està engegat (no es modifica)."
            return 0
        fi
        log_info "$name: ja existeix; es torna a aplicar la configuració."
    else
        log_info "$name: clon enllaçat de $tpl -> xarxa $network"
        vbox clonevm "$tpl" --snapshot "$TPL_SNAPSHOT_NAME" --options link \
            --name "$name" --groups "$group" --register >/dev/null
    fi

    dir="$(vm_dir "$name")"
    vbox modifyvm "$name" \
        --description "VirtualCorp: ${role}. Xarxa ${network}, IPv4 prevista ${ipv4} (DHCP). Clon enllaçat de ${tpl}." \
        --groups "$group" --cpus "$cpus" --memory "$memory" \
        --nic1 intnet --intnet1 "$network" --mac-address1 "$(mac_to_vbox "$mac")" --cable-connected1 on \
        --nic2 none --nic3 none --nic4 none \
        --boot1 disk --boot2 none --boot3 none --boot4 none \
        --uart1 0x3F8 4 --uart-mode1 file "$dir/serial.log"
    vbox setextradata "$name" "$DMI_HOSTNAME_KEY" "vcorp-hostname=${name}"
}

# Arrenca un clon, espera "<nom> login:" a la consola sèrie i l'atura.
# Escriu el resultat a $2 (OK|FALLA <motiu>).
boot_check() {
    local name="$1" result_file="$2" serial elapsed=0
    serial="$(vm_dir "$name")/serial.log"

    if vm_is_running "$name"; then
        vm_shutdown "$name" 120
    fi
    rm -f "$serial"
    if ! vbox startvm "$name" --type headless >/dev/null 2>&1; then
        echo "FALLA no s'ha pogut arrencar" > "$result_file"
        return 0
    fi
    while [ "$elapsed" -lt "$BOOT_CHECK_TIMEOUT" ]; do
        if [ -f "$serial" ] && grep -aEq "(^|[^a-z0-9-])${name} login:" "$serial"; then
            break
        fi
        sleep 5
        elapsed=$((elapsed + 5))
    done
    if [ "$elapsed" -ge "$BOOT_CHECK_TIMEOUT" ]; then
        vm_screenshot "$name" "$BUILD_DIR/boot-check-${name}.png"
        echo "FALLA sense inici de sessió '${name} login:' en ${BOOT_CHECK_TIMEOUT}s" > "$result_file"
    else
        echo "OK arrenca en ${elapsed}s i mostra '${name} login:'" > "$result_file"
    fi
    vm_shutdown "$name" 120
}

boot_check_all() {
    local names=("$@") name pids=() results_dir failures=0
    results_dir="$BUILD_DIR/boot-check"
    rm -rf "$results_dir"
    mkdir -p "$results_dir"

    log_info "Comprovant l'arrencada dels clons (${BOOT_CHECK_PARALLEL} alhora)..."
    for name in "${names[@]}"; do
        boot_check "$name" "$results_dir/$name" &
        pids+=("$!")
        if [ "${#pids[@]}" -ge "$BOOT_CHECK_PARALLEL" ]; then
            wait "${pids[@]}"
            pids=()
        fi
    done
    [ "${#pids[@]}" -eq 0 ] || wait "${pids[@]}"

    for name in "${names[@]}"; do
        if grep -q '^OK' "$results_dir/$name" 2>/dev/null; then
            log_ok "$name: $(cut -d' ' -f2- "$results_dir/$name")"
        else
            log_err "$name: $(cut -d' ' -f2- "$results_dir/$name" 2>/dev/null || echo 'sense resultat')"
            failures=$((failures + 1))
        fi
    done
    return "$failures"
}

main() {
    local only=("$@")
    local hostname source group network ipv4 mac cpus memory role row
    local clone_rows=() clones=() pve_row=""

    log_info "=========================================="
    log_info "[+] FASE 2: desplegament dels equips de la delegació ${DELEGATION_ID}"
    log_info "=========================================="

    while IFS= read -r row; do
        IFS=$'\t' read -r hostname source group network ipv4 mac cpus memory role <<<"$row"
        if [ "${#only[@]}" -gt 0 ] && [[ " ${only[*]} " != *" ${hostname} "* ]]; then
            continue
        fi
        case "$source" in
            server|desktop) clone_rows+=("$row") ;;
            proxmox) pve_row="$row" ;;
            *)
                log_err "$hostname: origen desconegut '$source' a $ADDRESS_PLAN"
                exit 1
                ;;
        esac
    done < <(address_plan_rows)

    local failures=0
    if [ "${#clone_rows[@]}" -gt 0 ]; then
        check_templates $(printf '%s\n' "${clone_rows[@]}" | cut -f2)
        for row in "${clone_rows[@]}"; do
            IFS=$'\t' read -r hostname source group network ipv4 mac cpus memory role <<<"$row"
            deploy_clone "$hostname" "$source" "$group" "$network" "$ipv4" "$mac" "$cpus" "$memory" "$role"
            clones+=("$hostname")
        done
        log_ok "${#clones[@]} clons enllaçats preparats."
        boot_check_all "${clones[@]}" || failures=$?
    fi

    if [ -n "$pve_row" ]; then
        IFS=$'\t' read -r hostname source group network ipv4 mac cpus memory role <<<"$pve_row"
        deploy_pve "$hostname" "$group" "$network" "$ipv4" "$mac" "$cpus" "$memory"
    fi

    if [ "$failures" -gt 0 ]; then
        log_err "[!] Desplegament acabat amb $failures equips que no han arrencat correctament."
        exit 1
    fi
    log_ok "[+] Equips desplegats. Comproveu-ho amb: make validate-equipment"
}

main "$@"
