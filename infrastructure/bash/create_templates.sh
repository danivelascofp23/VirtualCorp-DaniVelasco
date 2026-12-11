#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Fase 1: creació dels templates Debian (make create_templates)
# =============================================================================
# Per a cada template (server i desktop):
#   1. Descarrega la ISO de Debian fixada a configs/versions.conf i en valida
#      la suma SHA256.
#   2. Genera una ISO d'instal·lació desatesa: preseed + fitxers de
#      personalització + arrencada automàtica (isolinux i GRUB).
#   3. Crea la VM, l'instal·la sense intervenció i espera que s'apagui.
#   4. L'arrenca, en comprova els requisits per SSH (informe a
#      docs/evidencies/activitat-02/) i la segella per clonar.
#   5. Desconnecta la xarxa NAT de construcció i fa la instantània "base"
#      que faran servir els clons enllaçats.
#
# Idempotent: un template que ja té la instantània "base" no es torna a crear.
# Per reconstruir-lo: make delete-templates (cal esborrar abans els clons).
#
# Ús: create_templates.sh [server] [desktop]   (per defecte, tots dos)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"
source "$SCRIPT_DIR/vm_lib.sh"

DEBIAN_TEMPLATE_DIR="${CONFIGS_DIR}/debian"
INSTALL_TIMEOUT="${TEMPLATE_INSTALL_TIMEOUT:-3600}"

check_prerequisites_templates() {
    local cmd missing=0
    for cmd in xorriso openssl curl sha256sum ssh ssh-keygen; do
        command -v "$cmd" >/dev/null 2>&1 || { log_err "Falta l'ordre '$cmd'."; missing=1; }
    done
    if [ -z "$DEBIAN_SYSADMIN_PASSWORD" ]; then
        log_err "Falta DEBIAN_SYSADMIN_PASSWORD (contrasenya de consola de sysadmin)."
        log_err "Definiu-la al vostre .env local (no es versiona). Vegeu .env.example."
        missing=1
    fi
    [ -s "$SYSADMIN_PRIVATE_KEY_FILE" ] || { log_err "Falta la clau privada $SYSADMIN_PRIVATE_KEY_FILE (make ssh-keys)."; missing=1; }
    authorized_keys_content >/dev/null || missing=1
    [ "$missing" -eq 0 ] || exit 1
}

# Genera la ISO d'instal·lació desatesa d'un template
build_installer_iso() {
    local kind="$1" name="$2" workdir="$3" iso_out="$4"
    local boot_args packages

    mkdir -p "$workdir/vcorp"
    packages="$(read_list "$DEBIAN_TEMPLATE_DIR/packages-${kind}.list")"

    render_template "$DEBIAN_TEMPLATE_DIR/preseed.cfg.tpl" "$workdir/preseed.cfg" \
        "LOCALE=$VCORP_LOCALE" \
        "LANGUAGE=${VCORP_LOCALE%%_*}" \
        "COUNTRY=$(cut -d_ -f2 <<<"${VCORP_LOCALE%%.*}")" \
        "KEYMAP=$VCORP_KEYMAP" \
        "HOSTNAME=$name" \
        "DOMAIN=$VCORP_DOMAIN" \
        "MIRROR_HOST=$DEBIAN_MIRROR_HOST" \
        "MIRROR_DIR=$DEBIAN_MIRROR_DIR" \
        "PASSWORD_HASH=$(hash_password "$DEBIAN_SYSADMIN_PASSWORD")" \
        "TIMEZONE=$VCORP_TIMEZONE" \
        "PACKAGES=$packages" \
        "KIND=$kind"
    chmod 600 "$workdir/preseed.cfg"

    cp "$DEBIAN_TEMPLATE_DIR"/files/* "$workdir/vcorp/"
    authorized_keys_content > "$workdir/vcorp/authorized_keys"
    cat > "$workdir/vcorp/template-info" <<EOF
TEMPLATE=$name
KIND=$kind
DEBIAN_ISO=$DEBIAN_ISO_FILENAME
DOMAIN=$VCORP_DOMAIN
DELEGATION=$DELEGATION_ID
BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

    boot_args="auto=true priority=critical preseed/file=/cdrom/preseed.cfg locale=${VCORP_LOCALE} keymap=${VCORP_KEYMAP} hostname=${name} domain=${VCORP_DOMAIN}"

    # Arrencada BIOS (isolinux): entra directament a la instal·lació desatesa
    cat > "$workdir/isolinux.cfg" <<EOF
# VirtualCorp: instal·lació desatesa del template $name
default vcorp
prompt 0
timeout 1
label vcorp
  kernel /install.amd/vmlinuz
  append vga=788 initrd=/install.amd/initrd.gz ${boot_args} --- quiet
EOF
    # Arrencada UEFI (GRUB): mateix comportament
    cat > "$workdir/grub.cfg" <<EOF
# VirtualCorp: instal·lació desatesa del template $name
set timeout=1
set default=0
menuentry "VirtualCorp - instal.lacio desatesa ($name)" {
    linux /install.amd/vmlinuz ${boot_args} --- quiet
    initrd /install.amd/initrd.gz
}
EOF

    rm -f "$iso_out"
    log_info "Generant la ISO desatesa $(basename "$iso_out")"
    xorriso -indev "$ISO_DIR/$DEBIAN_ISO_FILENAME" -outdev "$iso_out" \
        -map "$workdir/preseed.cfg" /preseed.cfg \
        -map "$workdir/vcorp" /vcorp \
        -map "$workdir/isolinux.cfg" /isolinux/isolinux.cfg \
        -map "$workdir/grub.cfg" /boot/grub/grub.cfg \
        -boot_image any replay >"$workdir/xorriso.log" 2>&1 \
        || { log_err "xorriso ha fallat: vegeu $workdir/xorriso.log"; return 1; }
}

create_template_vm() {
    local name="$1" memory="$2" cpus="$3" vram="$4" disk_gb="$5" ssh_port="$6" iso="$7"
    local dir

    vbox createvm --name "$name" --ostype Debian13_64 --groups "$VM_TEMPLATES_GROUP" --register >/dev/null
    dir="$(vm_dir "$name")"
    vbox modifyvm "$name" \
        --description "VirtualCorp: template Debian ${DEBIAN_VERSION} ($name). Base dels clons enllaçats." \
        --memory "$memory" --cpus "$cpus" --ioapic on --firmware bios --rtc-use-utc on \
        --graphicscontroller vmsvga --vram "$vram" --audio-enabled off --usb-ohci off \
        --boot1 dvd --boot2 disk --boot3 none --boot4 none \
        --nic1 nat --nat-pf1 "ssh,tcp,127.0.0.1,${ssh_port},,22" \
        --uart1 0x3F8 4 --uart-mode1 file "$dir/serial.log"
    vbox createmedium disk --filename "$dir/${name}.vdi" --size $((disk_gb * 1024)) --format VDI >/dev/null
    vbox storagectl "$name" --name SATA --add sata --controller IntelAhci --portcount 2
    vbox storageattach "$name" --storagectl SATA --port 0 --device 0 --type hdd --medium "$dir/${name}.vdi"
    vbox storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$iso"
}

build_template() {
    local kind="$1" name memory cpus vram disk_gb ssh_port
    case "$kind" in
        server)  name="$TPL_SERVER_NAME";  memory=1024; cpus=2; vram=16; disk_gb="$TPL_SERVER_DISK_GB";  ssh_port="$TPL_SERVER_SSH_PORT" ;;
        desktop) name="$TPL_DESKTOP_NAME"; memory=2048; cpus=2; vram=64; disk_gb="$TPL_DESKTOP_DISK_GB"; ssh_port="$TPL_DESKTOP_SSH_PORT" ;;
        *) log_err "Tipus de template desconegut: $kind"; return 1 ;;
    esac

    log_info "=========================================="
    log_info "Template ${kind}: ${name}"
    log_info "=========================================="

    if vm_exists "$name"; then
        if vm_has_snapshot "$name" "$TPL_SNAPSHOT_NAME"; then
            log_ok "'$name' ja existeix amb la instantània '$TPL_SNAPSHOT_NAME': no es torna a crear."
            return 0
        fi
        log_warn "'$name' existeix però no està acabat (sense instantània '$TPL_SNAPSHOT_NAME'): es recrea."
        vbox controlvm "$name" poweroff >/dev/null 2>&1 || true
        wait_vm_poweroff "$name" 60 || true
        vbox unregistervm "$name" --delete
    fi

    local workdir="$BUILD_DIR/$name"
    local iso="$workdir/${name}-installer.iso"
    rm -rf "$workdir"
    mkdir -p "$workdir"
    chmod 700 "$workdir"

    build_installer_iso "$kind" "$name" "$workdir" "$iso"
    create_template_vm "$name" "$memory" "$cpus" "$vram" "$disk_gb" "$ssh_port" "$iso"

    log_info "Instal·lació desatesa de Debian en curs (pot trigar ${INSTALL_TIMEOUT}s com a màxim)..."
    local start=$SECONDS
    vbox startvm "$name" --type headless >/dev/null
    if ! wait_vm_poweroff "$name" "$INSTALL_TIMEOUT"; then
        vm_screenshot "$name" "$workdir/install-timeout.png"
        log_err "La instal·lació de '$name' no ha acabat en ${INSTALL_TIMEOUT}s."
        return 1
    fi
    log_ok "Instal·lació acabada en $(( (SECONDS - start) / 60 )) min."

    vbox storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive

    log_info "Primera arrencada de '$name' per comprovar-lo..."
    vbox startvm "$name" --type headless >/dev/null
    if ! wait_ssh_template "$ssh_port" 300; then
        vm_screenshot "$name" "$workdir/ssh-timeout.png"
        log_err "No hi ha accés SSH a '$name' amb la clau personal."
        return 1
    fi

    mkdir -p "$EVIDENCE_DIR_ACT2"
    local report="$EVIDENCE_DIR_ACT2/template-${name}.txt"
    {
        echo "# Informe del template $name ($(date '+%Y-%m-%d %H:%M:%S'))"
        echo "# Generat per create_templates.sh en entrar per SSH amb la clau personal (sysadmin)."
        ssh_template "$ssh_port" 'bash -s' -- "$kind" < "$SCRIPT_DIR/remote/template_report.sh"
    } > "$report" 2>&1 && report_ok=1 || report_ok=0
    cat "$report"
    if [ "$report_ok" -ne 1 ]; then
        log_err "El template '$name' no compleix els requisits (vegeu $report)."
        return 1
    fi

    log_info "Segellant '$name' per a la clonació (machine-id, claus de host, registres)..."
    ssh_template "$ssh_port" 'sudo /usr/local/sbin/vcorp-seal --poweroff' >/dev/null 2>&1 || true
    if ! wait_vm_poweroff "$name" 180; then
        log_warn "'$name' no s'ha apagat sol després de segellar-lo: apagada forçada."
        vbox controlvm "$name" poweroff >/dev/null 2>&1 || true
        wait_vm_poweroff "$name" 60
    fi

    # El template no conserva cap interfície NAT: els clons tindran només xarxes internes.
    vbox modifyvm "$name" --nat-pf1 delete ssh
    vbox modifyvm "$name" --nic1 null --boot1 disk --boot2 none
    vbox snapshot "$name" take "$TPL_SNAPSHOT_NAME" \
        --description "Template $kind segellat. Debian ISO ${DEBIAN_ISO_FILENAME}. $(date '+%Y-%m-%d %H:%M')" >/dev/null

    # La ISO i el preseed generats inclouen el hash de la contrasenya: no es conserven.
    rm -rf "$workdir"
    log_ok "Template '$name' creat amb la instantània '$TPL_SNAPSHOT_NAME'."
}

main() {
    local kinds=("$@")
    [ "${#kinds[@]}" -gt 0 ] || kinds=(server desktop)

    log_info "=========================================="
    log_info "[+] FASE 1: creació dels templates Debian ${DEBIAN_VERSION}"
    log_info "=========================================="

    check_prerequisites_templates
    download_iso "$DEBIAN_ISO_URL" "$ISO_DIR/$DEBIAN_ISO_FILENAME" "$DEBIAN_ISO_SHA256"

    local kind
    for kind in "${kinds[@]}"; do
        build_template "$kind"
    done

    log_ok "[+] Templates preparats: ${kinds[*]}"
}

main "$@"
