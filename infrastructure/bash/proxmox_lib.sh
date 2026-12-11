#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Instal·lació desatesa de Proxmox VE a pve01
# =============================================================================
# pve01 no surt de cap template: s'instal·la des de la ISO oficial de
# Proxmox VE (versió fixada a configs/versions.conf) amb l'instal·lador
# automàtic de Proxmox:
#   - /answer.toml: respostes (nom, xarxa estàtica, claus SSH, disc ext4/LVM).
#   - /auto-installer-mode.toml amb mode = "iso": fa que el GRUB de la ISO
#     arrenqui sol l'entrada "Install Proxmox VE (Automated)".
# Són els mateixos dos fitxers que hi afegeix l'eina oficial
# "proxmox-auto-install-assistant prepare-iso --fetch-from iso", amb la mateixa
# ordre xorriso (conservant l'UUID de la ISO). Així no cal instal·lar el
# repositori de Proxmox a l'amfitrió.
#
# Requereix common.sh i vm_lib.sh carregats.
# =============================================================================

PVE_INSTALL_TIMEOUT="${PVE_INSTALL_TIMEOUT:-3600}"
PVE_INSTALLED_KEY="VirtualCorp/Installed"

check_prerequisites_pve() {
    local missing=0
    if [ -z "$PVE_ROOT_PASSWORD" ]; then
        log_err "Falta PVE_ROOT_PASSWORD (contrasenya de root de pve01). Definiu-la al vostre .env."
        missing=1
    fi
    command -v xorriso >/dev/null 2>&1 || { log_err "Falta l'ordre 'xorriso'."; missing=1; }
    command -v openssl >/dev/null 2>&1 || { log_err "Falta l'ordre 'openssl'."; missing=1; }
    authorized_keys_content >/dev/null || missing=1
    [ "$missing" -eq 0 ]
}

# Comprova que l'amfitrió pot donar a pve01 els recursos demanats sense
# quedar-se sense memòria ni processadors per a la resta de la infraestructura,
# i que el processador té extensions de virtualització (VT-x / AMD-V).
check_host_for_pve() {
    local cpus="$1" memory_mb="$2"
    local host_cpus host_mem_mb
    host_cpus="$(nproc)"
    host_mem_mb="$(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo)"

    if ! grep -Eqw 'vmx|svm' /proc/cpuinfo; then
        log_err "El processador de l'amfitrió no exposa VT-x/AMD-V (activeu-ho a la BIOS/UEFI)."
        return 1
    fi
    if [ "$cpus" -gt $((host_cpus / 2)) ]; then
        log_err "pve01 demana $cpus vCPU i l'amfitrió en té $host_cpus: no se n'hi pot donar més de la meitat."
        return 1
    fi
    if [ "$memory_mb" -gt $((host_mem_mb / 2)) ]; then
        log_err "pve01 demana ${memory_mb} MB i l'amfitrió en té ${host_mem_mb} MB: no se n'hi pot donar més de la meitat."
        return 1
    fi
    log_ok "Amfitrió: ${host_cpus} CPU, ${host_mem_mb} MB de RAM, virtualització per maquinari disponible."
}

# Genera la ISO de Proxmox VE amb el fitxer de respostes incrustat
build_pve_iso() {
    local name="$1" cidr="$2" mac="$3" workdir="$4" iso_out="$5"
    local keys="" key uuid country

    while IFS= read -r key; do
        [ -n "$key" ] || continue
        keys+="    \"${key}\","$'\n'
    done < <(authorized_keys_content)
    keys="${keys%$'\n'}"
    country="$(cut -d_ -f2 <<<"${VCORP_LOCALE%%.*}" | tr '[:upper:]' '[:lower:]')"

    render_template "$CONFIGS_DIR/proxmox/answer.toml.tpl" "$workdir/answer.toml" \
        "KEYMAP=$VCORP_KEYMAP" \
        "COUNTRY=$country" \
        "FQDN=${name}.${VCORP_DOMAIN}" \
        "DOMAIN=$VCORP_DOMAIN" \
        "TIMEZONE=$VCORP_TIMEZONE" \
        "ROOT_PASSWORD_HASH=$(hash_password "$PVE_ROOT_PASSWORD")" \
        "ROOT_SSH_KEYS=$keys" \
        "CIDR=$cidr" \
        "GATEWAY=$PVE_GATEWAY" \
        "DNS=$PVE_DNS" \
        "MAC_PLAIN=$(tr -d ':' <<<"$mac" | tr '[:upper:]' '[:lower:]')"
    chmod 600 "$workdir/answer.toml"

    printf 'mode = "iso"\npartition_label = "proxmox-ais"\n' > "$workdir/auto-installer-mode.toml"

    log_info "Preparant la ISO automàtica de Proxmox VE ${PROXMOX_VERSION}"
    cp "$ISO_DIR/$PROXMOX_ISO_FILENAME" "$iso_out"
    chmod 600 "$iso_out"
    uuid="$(xorriso -dev "$iso_out" -report_system_area cmd 2>/dev/null \
        | sed -n "s/^-volume_date uuid '\{0,1\}\([0-9]*\)'\{0,1\}$/\1/p" | head -n 1)"
    if [ -z "$uuid" ]; then
        log_err "No s'ha pogut llegir l'UUID de la ISO de Proxmox."
        return 1
    fi
    xorriso -boot_image any keep -volume_date uuid "$uuid" -dev "$iso_out" \
        -map "$workdir/auto-installer-mode.toml" /auto-installer-mode.toml \
        -map "$workdir/answer.toml" /answer.toml >"$workdir/xorriso.log" 2>&1 \
        || { log_err "xorriso ha fallat: vegeu $workdir/xorriso.log"; return 1; }
}

create_pve_vm() {
    local name="$1" group="$2" network="$3" mac="$4" cpus="$5" memory="$6" iso="$7"
    local dir

    vbox createvm --name "$name" --ostype Debian13_64 --groups "$group" --register >/dev/null
    dir="$(vm_dir "$name")"
    vbox modifyvm "$name" \
        --description "VirtualCorp: Proxmox VE ${PROXMOX_VERSION} (instal·lació desatesa). Xarxa ${network}." \
        --memory "$memory" --cpus "$cpus" --ioapic on --firmware bios --rtc-use-utc on \
        --hwvirtex on --nested-paging on --nested-hw-virt on \
        --graphicscontroller vmsvga --vram 16 --audio-enabled off --usb-ohci off \
        --boot1 dvd --boot2 disk --boot3 none --boot4 none \
        --nic1 intnet --intnet1 "$network" --mac-address1 "$(mac_to_vbox "$mac")" \
        --cable-connected1 on --nic-promisc1 allow-all \
        --uart1 0x3F8 4 --uart-mode1 file "$dir/serial.log"
    vbox createmedium disk --filename "$dir/${name}.vdi" --size $((PVE_DISK_GB * 1024)) --format VDI >/dev/null
    vbox storagectl "$name" --name SATA --add sata --controller IntelAhci --portcount 2
    vbox storageattach "$name" --storagectl SATA --port 0 --device 0 --type hdd --medium "$dir/${name}.vdi"
    vbox storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$iso"
}

wait_ssh_pve() {
    local ip="$1" timeout="${2:-600}" elapsed=0
    while [ "$elapsed" -lt "$timeout" ]; do
        if ssh_internal root "$ip" true 2>/dev/null; then
            return 0
        fi
        sleep 10
        elapsed=$((elapsed + 10))
    done
    return 1
}

# deploy_pve NOM GRUP XARXA CIDR MAC CPUS MEMÒRIA
deploy_pve() {
    local name="$1" group="$2" network="$3" cidr="$4" mac="$5" cpus="$6" memory="$7"
    local ip="${cidr%/*}"

    log_info "=========================================="
    log_info "$name: Proxmox VE ${PROXMOX_VERSION} (${cidr}, xarxa ${network})"
    log_info "=========================================="

    if vm_exists "$name" && [ -n "$(vbox getextradata "$name" "$PVE_INSTALLED_KEY" | sed -n 's/^Value: //p')" ]; then
        log_ok "'$name' ja està instal·lat: no es reinstal·la."
        if ! vm_is_running "$name"; then
            vbox startvm "$name" --type headless >/dev/null
        fi
        wait_ssh_pve "$ip" 600 || { log_err "No hi ha accés SSH a $name ($ip)."; return 1; }
        log_ok "$name respon per SSH a $ip."
        return 0
    fi

    check_prerequisites_pve
    check_host_for_pve "$cpus" "$memory"
    download_iso "$PROXMOX_ISO_URL" "$ISO_DIR/$PROXMOX_ISO_FILENAME" "$PROXMOX_ISO_SHA256"

    if vm_exists "$name"; then
        log_warn "'$name' existeix però la instal·lació no es va completar: es recrea."
        vbox controlvm "$name" poweroff >/dev/null 2>&1 || true
        wait_vm_poweroff "$name" 60 || true
        vbox unregistervm "$name" --delete
    fi

    local workdir="$BUILD_DIR/$name"
    local iso="$workdir/proxmox-ve_${PROXMOX_VERSION}-auto-from-iso.iso"
    rm -rf "$workdir"
    mkdir -p "$workdir"
    chmod 700 "$workdir"

    build_pve_iso "$name" "$cidr" "$mac" "$workdir" "$iso"
    create_pve_vm "$name" "$group" "$network" "$mac" "$cpus" "$memory" "$iso"
    log_ok "VM '$name' creada: ${cpus} vCPU, ${memory} MB, disc ${PVE_DISK_GB} GB, virtualització niada activada."

    log_info "Instal·lació desatesa de Proxmox VE en curs (màxim ${PVE_INSTALL_TIMEOUT}s)..."
    local start=$SECONDS
    vbox startvm "$name" --type headless >/dev/null
    if ! wait_vm_poweroff "$name" "$PVE_INSTALL_TIMEOUT"; then
        vm_screenshot "$name" "$workdir/install-timeout.png"
        log_err "La instal·lació de '$name' no ha acabat en ${PVE_INSTALL_TIMEOUT}s."
        return 1
    fi
    log_ok "Instal·lació acabada en $(( (SECONDS - start) / 60 )) min."

    vbox storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
    vbox modifyvm "$name" --boot1 disk --boot2 none
    forget_internal_host_key "$ip"

    vbox startvm "$name" --type headless >/dev/null
    if ! wait_ssh_pve "$ip" 600; then
        vm_screenshot "$name" "$workdir/ssh-timeout.png"
        log_err "$name no respon per SSH a $ip després d'instal·lar-lo."
        return 1
    fi
    vbox setextradata "$name" "$PVE_INSTALLED_KEY" "Proxmox VE ${PROXMOX_VERSION} $(date '+%Y-%m-%d %H:%M')"

    # La ISO preparada i el fitxer de respostes inclouen el hash de la contrasenya.
    rm -rf "$workdir"
    log_ok "$name instal·lat i accessible per SSH a $ip (root, clau)."
}
