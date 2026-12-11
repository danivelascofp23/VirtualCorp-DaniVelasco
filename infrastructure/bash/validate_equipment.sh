#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Validació de l'activitat 2 (make validate-equipment)
# =============================================================================
# Comprova, a partir de configs/address-plan.tsv:
#   1. Templates: existeixen, tenen la instantània base i cap xarxa NAT.
#   2. Equips: existeixen amb el nom, grup, CPU i memòria del pla; els Debian
#      són clons enllaçats del template correcte; la NIC 1 és a la xarxa
#      interna i amb la MAC del pla.
#   3. Xarxes: cap màquina de VirtualCorp té NAT excepte mikrotik0 (router0).
#   4. pve01: virtualització niada a VirtualBox i, per SSH (saltant per
#      mikrotik0): nom, IP estàtica, Proxmox VE, emmagatzematge, KVM funcional,
#      claus autoritzades i ping als quatre routers i a Internet.
#   5. Accés SSH real a un clon (dbsrv) amb la clau personal: des de pve01 per
#      IPv6 d'enllaç local, perquè encara no hi ha DHCP.
# Desa la sortida a docs/evidencies/activitat-02/.
#
# Ús: validate_equipment.sh [templates|equipment|no_nat|pve|clone_ssh]...  (per defecte, totes)
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"
source "$SCRIPT_DIR/vm_lib.sh"

FAILS=0
ok()   { log_ok "$*"; }
fail() { log_err "$*"; FAILS=$((FAILS + 1)); }
section() { echo; log_info "=== $* ==="; }

ROUTER_IPS=(
    "mikrotik0 10.${DELEGATION_ID}.0.129"
    "mikrotik1 10.${DELEGATION_ID}.0.226"
    "mikrotik2 10.${DELEGATION_ID}.0.230"
    "mikrotik3 10.${DELEGATION_ID}.0.234"
)
PUBLIC_IP="${PUBLIC_IP:-1.1.1.1}"
SSH_CLONE_TEST="${SSH_CLONE_TEST:-dbsrv}"

# Fitxer de base d'un disc (seguint la cadena de discos diferencials)
medium_base_location() {
    local uuid="$1" info parent
    while :; do
        info="$(vbox showmediuminfo disk "$uuid" 2>/dev/null)" || return 1
        parent="$(sed -n 's/^Parent UUID:[[:space:]]*//p' <<<"$info")"
        if [ -z "$parent" ] || [ "$parent" = "base" ]; then
            sed -n 's/^Location:[[:space:]]*//p' <<<"$info"
            return 0
        fi
        uuid="$parent"
    done
}

check_templates() {
    section "Templates Debian"
    local tpl nic report
    for tpl in "$TPL_SERVER_NAME" "$TPL_DESKTOP_NAME"; do
        if ! vm_exists "$tpl"; then fail "$tpl: no existeix"; continue; fi
        vm_has_snapshot "$tpl" "$TPL_SNAPSHOT_NAME" \
            && ok "$tpl: instantània '$TPL_SNAPSHOT_NAME' per als clons enllaçats" \
            || fail "$tpl: sense instantània '$TPL_SNAPSHOT_NAME'"
        nic="$(vm_info "$tpl" nic1)"
        [ "$nic" != "nat" ] && ok "$tpl: sense interfície NAT (nic1=$nic)" || fail "$tpl: conserva NAT"
        report="$EVIDENCE_DIR_ACT2/template-${tpl}.txt"
        if [ -f "$report" ] && grep -q '^RESULTAT: template .* correcte' "$report"; then
            ok "$tpl: informe de construcció correcte ($(basename "$report"))"
        else
            fail "$tpl: falta l'informe de construcció o té errors ($report)"
        fi
    done
}

check_equipment() {
    section "Equips del pla d'adreçament"
    local hostname source group network ipv4 mac cpus memory role
    local tpl base_loc tpl_loc n v
    while IFS=$'\t' read -r hostname source group network ipv4 mac cpus memory role; do
        if ! vm_exists "$hostname"; then fail "$hostname: no existeix"; continue; fi

        local errs=()
        [ "$(vm_info "$hostname" groups)" = "$group" ] || errs+=("grup $(vm_info "$hostname" groups) != $group")
        [ "$(vm_info "$hostname" cpus)" = "$cpus" ] || errs+=("cpus $(vm_info "$hostname" cpus) != $cpus")
        [ "$(vm_info "$hostname" memory)" = "$memory" ] || errs+=("memòria $(vm_info "$hostname" memory) != $memory")
        [ "$(vm_info "$hostname" nic1)" = "intnet" ] || errs+=("nic1=$(vm_info "$hostname" nic1)")
        [ "$(vm_info "$hostname" intnet1)" = "$network" ] || errs+=("xarxa $(vm_info "$hostname" intnet1) != $network")
        [ "$(vm_info "$hostname" macaddress1)" = "$(mac_to_vbox "$mac")" ] || errs+=("MAC $(vm_info "$hostname" macaddress1) != $(mac_to_vbox "$mac")")
        for n in 2 3 4 5 6 7 8; do
            v="$(vm_info "$hostname" "nic$n")"
            [ -z "$v" ] || [ "$v" = "none" ] || errs+=("nic$n=$v")
        done

        case "$source" in
            server|desktop)
                [ "$source" = server ] && tpl="$TPL_SERVER_NAME" || tpl="$TPL_DESKTOP_NAME"
                base_loc="$(medium_base_location "$(vm_info "$hostname" SATA-ImageUUID-0-0)")"
                tpl_loc="$(vm_dir "$tpl")/${tpl}.vdi"
                [ "$base_loc" = "$tpl_loc" ] || errs+=("no és un clon enllaçat de $tpl (base: $base_loc)")
                [ "$(vbox getextradata "$hostname" VBoxInternal/Devices/pcbios/0/Config/DmiChassisAssetTag | sed -n 's/^Value: //p')" = "vcorp-hostname=$hostname" ] \
                    || errs+=("falta l'etiqueta DMI del nom de màquina")
                ;;
            proxmox)
                tpl="ISO Proxmox VE"
                [ "$(vm_info "$hostname" nested-hw-virt)" = "on" ] || errs+=("virtualització niada desactivada")
                # La política promíscua només surt a la sortida llegible de showvminfo
                vbox showvminfo "$hostname" | grep '^NIC 1:' | grep -q 'Promisc Policy: allow-all' \
                    || errs+=("NIC 1 sense mode promiscu (bridge de Proxmox)")
                ;;
        esac

        if [ "${#errs[@]}" -eq 0 ]; then
            ok "$(printf '%-10s %-8s %-13s %-15s %s  <- %s' "$hostname" "$source" "$network" "$ipv4" "$mac" "$tpl")"
        else
            fail "$hostname: $(IFS='; '; echo "${errs[*]}")"
        fi
    done < <(address_plan_rows)
}

check_no_nat() {
    section "Xarxes: només router0 (mikrotik0) amb NAT"
    local uuid name groups n v nat_vms=()
    while read -r uuid; do
        name="$(vm_info "$uuid" name)"
        groups="$(vm_info "$uuid" groups)"
        [[ "$groups" == "$VBOX_ROOT_GROUP"* ]] || continue
        for n in 1 2 3 4 5 6 7 8; do
            v="$(vm_info "$uuid" "nic$n")"
            if [ "$v" = "nat" ] || [ "$v" = "natnetwork" ] || [ "$v" = "bridged" ]; then
                nat_vms+=("$name(nic$n=$v)")
            fi
        done
    done < <(vbox list vms | sed -E 's/.*\{([^}]+)\}$/\1/')
    if [ "${#nat_vms[@]}" -eq 1 ] && [[ "${nat_vms[0]}" == mikrotik0\(* ]]; then
        ok "Només ${nat_vms[0]} té sortida a l'exterior; la resta, només xarxes internes."
    else
        fail "Interfícies amb sortida a l'exterior: ${nat_vms[*]:-cap}"
    fi
}

check_pve() {
    section "pve01 (Proxmox VE)"
    local row hostname source group network cidr mac cpus memory role ip
    row="$(address_plan_rows | awk -F'\t' '$2 == "proxmox"' | head -n 1)"
    [ -n "$row" ] || { fail "No hi ha cap equip proxmox al pla"; return; }
    IFS=$'\t' read -r hostname source group network cidr mac cpus memory role <<<"$row"
    ip="${cidr%/*}"

    if ! vm_is_running "$hostname"; then
        log_info "Arrencant $hostname per validar-lo..."
        vbox startvm "$hostname" --type headless >/dev/null
    fi
    local elapsed=0
    until ssh_internal root "$ip" true 2>/dev/null; do
        sleep 10; elapsed=$((elapsed + 10))
        [ "$elapsed" -lt 600 ] || { fail "$hostname: sense accés SSH a $ip"; return; }
    done
    ok "$hostname: accés SSH com a root amb la clau personal (saltant per mikrotik0)"

    local out
    out="$(ssh_internal root "$ip" 'bash -s' <<EOF
echo "hostname=\$(hostname -f)"
echo "pveversion=\$(pveversion)"
echo "addr=\$(ip -4 -o addr show vmbr0 | awk '{print \$4}' | head -n1)"
echo "gateway=\$(ip -4 route show default | awk '{print \$3}' | head -n1)"
echo "rootfs=\$(findmnt -no FSTYPE /)"
echo "storages=\$(pvesm status 2>/dev/null | awk 'NR>1 {printf "%s(%s) ", \$1, \$2}')"
echo "cpuflags=\$(grep -Ewo 'vmx|svm' /proc/cpuinfo | sort -u | tr '\n' ' ')"
echo "kvmdev=\$(test -c /dev/kvm && echo yes || echo no)"
echo "kvmmods=\$(lsmod | awk '/^kvm/ {print \$1}' | tr '\n' ' ')"
# </dev/null: QEMU no ha de llegir l'script que bash -s rep per l'entrada estàndard
if timeout 5 qemu-system-x86_64 -accel kvm -machine q35 -m 64 -nodefaults -display none -no-reboot </dev/null >/tmp/kvmtest.log 2>&1; then rc=0; else rc=\$?; fi
echo "kvmtest=\$rc \$(head -c 200 /tmp/kvmtest.log | tr '\n' ' ')"
echo "rootkeys=\$(ssh-keygen -lf /root/.ssh/authorized_keys | awk '{print \$2}' | tr '\n' ' ')"
EOF
)"
    echo "$out" | sed 's/^/    /'

    local val
    val="$(sed -n 's/^hostname=//p' <<<"$out")"
    [ "$val" = "${hostname}.${VCORP_DOMAIN}" ] && ok "nom: $val" || fail "nom de màquina: $val"
    val="$(sed -n 's/^addr=//p' <<<"$out")"
    [ "$val" = "$cidr" ] && ok "adreça estàtica: $val (vmbr0)" || fail "adreça: $val (esperada $cidr)"
    val="$(sed -n 's/^gateway=//p' <<<"$out")"
    [ "$val" = "$PVE_GATEWAY" ] && ok "passarel·la: $val" || fail "passarel·la: $val"
    grep -q "^pveversion=pve-manager/" <<<"$out" && ok "$(sed -n 's/^pveversion=//p' <<<"$out")" || fail "Proxmox VE no respon"
    val="$(sed -n 's/^rootfs=//p' <<<"$out")"
    [ "$val" = "ext4" ] && ok "sistema de fitxers arrel: ext4 (sense ZFS)" || fail "sistema de fitxers arrel: $val"
    grep -q '^storages=.*lvmthin' <<<"$out" && ok "emmagatzematge: $(sed -n 's/^storages=//p' <<<"$out")" || fail "no hi ha emmagatzematge LVM-thin"
    grep -Eq '^cpuflags=.*(svm|vmx)' <<<"$out" && ok "la CPU virtual exposa: $(sed -n 's/^cpuflags=//p' <<<"$out")" || fail "la CPU de pve01 no exposa vmx/svm"
    grep -q '^kvmdev=yes' <<<"$out" && ok "/dev/kvm disponible; mòduls: $(sed -n 's/^kvmmods=//p' <<<"$out")" || fail "/dev/kvm no existeix"
    # 124 = timeout: QEMU ha arrencat una VM amb acceleració KVM i seguia funcionant
    grep -q '^kvmtest=124' <<<"$out" && ok "KVM funcional: QEMU arrenca una VM amb -accel kvm" || fail "QEMU no pot fer servir KVM: $(sed -n 's/^kvmtest=//p' <<<"$out")"

    local fp_aud fp_sys keys
    fp_aud="$(ssh-keygen -lf "$AUDIT_PUB_KEY_FILE" | awk '{print $2}')"
    fp_sys="$(ssh-keygen -lf "$SYSADMIN_PUB_KEY_FILE" | awk '{print $2}')"
    keys="$(sed -n 's/^rootkeys=//p' <<<"$out")"
    [[ "$keys" == *"$fp_aud"* ]] && ok "clau del professor autoritzada a root ($fp_aud)" || fail "falta la clau del professor a root"
    [[ "$keys" == *"$fp_sys"* ]] && ok "clau personal autoritzada a root ($fp_sys)" || fail "falta la clau personal a root"

    local entry name target
    for entry in "${ROUTER_IPS[@]}" "Internet $PUBLIC_IP"; do
        name="${entry%% *}"; target="${entry##* }"
        if ssh_internal root "$ip" "ping -c 2 -W 2 $target" >/dev/null 2>&1; then
            ok "ping de $hostname a $name ($target)"
        else
            fail "ping de $hostname a $name ($target)"
        fi
    done
}

# SSH real a un clon Debian de la xarxa privada, saltant per mikrotik0 i pve01.
# Sense DHCP el clon no té IPv4: s'hi arriba per IPv6 d'enllaç local (fe80::),
# que es localitza des de pve01 per la MAC del pla d'adreçament.
check_clone_ssh() {
    local name="$SSH_CLONE_TEST"
    section "Accés SSH a un clon ($name) amb la clau personal"
    local row mac pve_ip was_running=0 ll elapsed=0
    row="$(address_plan_rows | awk -F'\t' -v h="$name" '$1 == h')"
    [ -n "$row" ] || { fail "$name no és al pla"; return; }
    mac="$(cut -f6 <<<"$row")"
    pve_ip="$(address_plan_rows | awk -F'\t' '$2 == "proxmox" {sub(/\/.*/, "", $5); print $5; exit}')"
    [ "$(cut -f4 <<<"$row")" = "$(address_plan_rows | awk -F'\t' '$2 == "proxmox" {print $4; exit}')" ] \
        || { fail "$name no és a la mateixa xarxa que pve01"; return; }

    local serial
    serial="$(vm_dir "$name")/serial.log"
    if vm_is_running "$name"; then
        was_running=1
    else
        rm -f "$serial"
        vbox startvm "$name" --type headless >/dev/null
        # Espera l'inici de sessió a la consola sèrie: sshd ja està en marxa
        while [ "$elapsed" -lt 300 ] && ! grep -aEq "(^|[^a-z0-9-])${name} login:" "$serial" 2>/dev/null; do
            sleep 5; elapsed=$((elapsed + 5))
        done
        elapsed=0
    fi
    while [ "$elapsed" -lt 180 ]; do
        ll="$(ssh_internal root "$pve_ip" "ping -6 -c 2 -W 1 -I vmbr0 ff02::1 >/dev/null 2>&1; ip -6 neigh show dev vmbr0 | awk '\$2 == \"lladdr\" && tolower(\$3) == \"$mac\" && \$1 ~ /^fe80/ {print \$1; exit}'" 2>/dev/null)"
        [ -n "$ll" ] && break
        sleep 10; elapsed=$((elapsed + 10))
    done
    if [ -z "$ll" ]; then
        fail "$name: no respon per IPv6 d'enllaç local des de pve01"
    else
        local cfg="$BUILD_DIR/ssh_config_validate"
        mkdir -p "$BUILD_DIR"
        cat > "$cfg" <<EOF
Host *
    IdentityFile $SYSADMIN_PRIVATE_KEY_FILE
    IdentitiesOnly yes
    BatchMode yes
    ConnectTimeout 10
    LogLevel ERROR
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
Host vcorp-jump
    HostName $JUMP_HOST
    Port $JUMP_PORT
    User sysadmin
Host vcorp-pve
    HostName $pve_ip
    User root
    ProxyJump vcorp-jump
Host vcorp-clone
    HostName ${ll}%%vmbr0
    User sysadmin
    ProxyJump vcorp-pve
EOF
        local out attempt
        for attempt in 1 2 3; do
            ssh -F "$cfg" vcorp-clone true 2>/dev/null && break
            sleep 10
        done
        if out="$(ssh -F "$cfg" vcorp-clone 'echo "hostname=$(hostname)"; echo "template=$(sed -n s/^TEMPLATE=//p /etc/vcorp-template)"; echo "keys=$(ssh-keygen -lf ~/.ssh/authorized_keys | awk "{print \$2}" | tr "\n" " ")"; echo "dhcp=$(grep -E "^iface .* inet dhcp" /etc/network/interfaces)"; echo "machineid=$(cat /etc/machine-id)"; sudo -n true && echo sudo=ok' 2>&1)"; then
            echo "$out" | sed 's/^/    /'
            ok "$name: SSH com a sysadmin amb la clau personal (via mikrotik0 -> pve01 -> $ll)"
            grep -q "^hostname=${name}$" <<<"$out" && ok "$name: nom de màquina propi (heretat del template i personalitzat)" || fail "$name: nom de màquina incorrecte"
            grep -q "$(ssh-keygen -lf "$AUDIT_PUB_KEY_FILE" | awk '{print $2}')" <<<"$out" && ok "$name: clau del professor autoritzada" || fail "$name: falta la clau del professor"
            grep -q '^dhcp=iface' <<<"$out" && ok "$name: interfície configurada per DHCP" || fail "$name: la interfície no fa DHCP"
        else
            fail "$name: no s'hi pot entrar per SSH: $out"
        fi
    fi
    [ "$was_running" -eq 1 ] || vm_shutdown "$name" 120
}

main() {
    local checks=("$@")
    [ "${#checks[@]}" -gt 0 ] || checks=(templates equipment no_nat pve clone_ssh)
    local c
    for c in "${checks[@]}"; do
        declare -F "check_${c}" >/dev/null || { log_err "Comprovació desconeguda: $c (templates, equipment, no_nat, pve, clone_ssh)"; exit 1; }
    done
    mkdir -p "$EVIDENCE_DIR_ACT2"
    local evidence="$EVIDENCE_DIR_ACT2/validacio-$(date '+%Y%m%d-%H%M%S').txt"
    {
        log_info "Validació de l'activitat 2 - delegació ${DELEGATION_ID} ($(date '+%Y-%m-%d %H:%M:%S'))"
        local check
        for check in "${checks[@]}"; do
            "check_${check}"
        done
        echo
        if [ "$FAILS" -eq 0 ]; then
            log_ok "RESULTAT: totes les comprovacions són correctes."
        else
            log_err "RESULTAT: $FAILS comprovacions han fallat."
        fi
    } 2>&1 | tee "${evidence}.tmp"
    sed 's/\x1b\[[0-9;]*m//g' "${evidence}.tmp" > "$evidence"
    rm -f "${evidence}.tmp"
    log_info "Evidència desada a ${evidence#"$PROJECT_ROOT"/}"
    grep -q 'RESULTAT: totes les comprovacions són correctes' "$evidence"
}

main "$@"
