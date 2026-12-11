#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Funcions comunes per a VMs, ISO i plantilles de fitxers
# =============================================================================
# Requereix common.sh carregat abans (VBOXMANAGE_BIN, log_*, rutes).
# =============================================================================

vbox() {
    "$VBOXMANAGE_BIN" "$@"
}

vm_exists() {
    vbox showvminfo "$1" >/dev/null 2>&1
}

# Valor d'una clau de "showvminfo --machinereadable" (sense cometes)
vm_info() {
    local vm="$1" key="$2"
    vbox showvminfo "$vm" --machinereadable 2>/dev/null \
        | sed -n "s/^\"\{0,1\}${key}\"\{0,1\}=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" | head -n 1
}

vm_state() {
    vm_info "$1" VMState
}

vm_is_running() {
    [ "$(vm_state "$1")" = "running" ]
}

vm_dir() {
    dirname "$(vm_info "$1" CfgFile)"
}

vm_has_snapshot() {
    local vm="$1" snap="$2"
    vbox snapshot "$vm" list --machinereadable 2>/dev/null | grep -q "^SnapshotName[-0-9]*=\"${snap}\"$"
}

# Espera que la VM s'aturi (poweroff/aborted). Retorna 1 si s'esgota el temps.
wait_vm_poweroff() {
    local vm="$1" timeout="${2:-600}" elapsed=0 state
    while [ "$elapsed" -lt "$timeout" ]; do
        state="$(vm_state "$vm")"
        case "$state" in
            poweroff|aborted|saved) return 0 ;;
        esac
        sleep 10
        elapsed=$((elapsed + 10))
    done
    return 1
}

# Apagada ordenada (botó ACPI); si no respon, apagada forçada.
vm_shutdown() {
    local vm="$1" timeout="${2:-120}"
    vm_is_running "$vm" || return 0
    # Es repeteix la pulsació cada 10 s: si la VM encara arrenca, la primera
    # es pot perdre abans que systemd-logind l'escolti.
    local elapsed=0
    while [ "$elapsed" -lt "$timeout" ]; do
        vbox controlvm "$vm" acpipowerbutton >/dev/null 2>&1 || true
        wait_vm_poweroff "$vm" 10 && return 0
        elapsed=$((elapsed + 10))
    done
    if vm_is_running "$vm"; then
        log_warn "'$vm' no s'ha apagat amb ACPI en ${timeout}s: apagada forçada."
        vbox controlvm "$vm" poweroff >/dev/null 2>&1 || true
        wait_vm_poweroff "$vm" 60 || true
    fi
}

# Desa una captura de pantalla de la VM (diagnòstic quan una instal·lació falla)
vm_screenshot() {
    local vm="$1" out="$2"
    vbox controlvm "$vm" screenshotpng "$out" >/dev/null 2>&1 \
        && log_info "Captura de pantalla de '$vm': $out"
}

# --- ISO ----------------------------------------------------------------------

verify_sha256() {
    local file="$1" expected="$2"
    [ -n "$expected" ] || { log_err "No hi ha suma SHA256 configurada per a $(basename "$file")."; return 1; }
    echo "${expected}  ${file}" | sha256sum --check --status
}

# Descarrega una ISO de versió fixada i en comprova la suma SHA256.
# No canvia mai de versió: si la URL falla, s'atura i ho explica.
download_iso() {
    local url="$1" file="$2" sha="$3"
    mkdir -p "$(dirname "$file")"

    if [ -f "$file" ]; then
        if verify_sha256 "$file" "$sha"; then
            log_ok "ISO present i verificada: $(basename "$file")"
            return 0
        fi
        log_warn "La suma SHA256 de $(basename "$file") no coincideix: es torna a descarregar."
        rm -f "$file"
    fi

    log_info "Descarregant $(basename "$file") des de $url"
    if ! curl -fL --retry 3 --retry-delay 5 -o "${file}.part" "$url"; then
        rm -f "${file}.part"
        log_err "No s'ha pogut descarregar $url"
        log_err "No es canvia de versió automàticament: reviseu la URL a configs/versions.conf"
        log_err "(potser la versió s'ha mogut a l'arxiu del distribuïdor) i actualitzeu-la a consciència."
        return 1
    fi
    if ! verify_sha256 "${file}.part" "$sha"; then
        rm -f "${file}.part"
        log_err "La suma SHA256 de la ISO descarregada no coincideix amb configs/versions.conf."
        return 1
    fi
    mv "${file}.part" "$file"
    log_ok "ISO descarregada i verificada: $(basename "$file")"
}

# --- Plantilles de fitxers ----------------------------------------------------

# render_template ENTRADA SORTIDA CLAU=VALOR...
# Substitueix @@CLAU@@ per VALOR. Falla si en queda cap sense substituir.
render_template() {
    local in="$1" out="$2" pair key value content
    shift 2
    content="$(cat "$in")"
    shopt -u patsub_replacement 2>/dev/null || true
    for pair in "$@"; do
        key="${pair%%=*}"
        value="${pair#*=}"
        content="${content//@@${key}@@/${value}}"
    done
    if grep -o '@@[A-Z_]*@@' <<<"$content" | sort -u | grep -q .; then
        log_err "Marcadors sense substituir a $(basename "$in"): $(grep -o '@@[A-Z_]*@@' <<<"$content" | sort -u | tr '\n' ' ')"
        return 1
    fi
    printf '%s\n' "$content" > "$out"
}

# Hash SHA-512 (crypt) d'una contrasenya, sense passar-la per la línia d'ordres
hash_password() {
    printf '%s\n' "$1" | openssl passwd -6 -stdin
}

# Contingut d'un fitxer de llista: sense comentaris ni línies buides, en una línia
read_list() {
    sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$1" | grep -v '^$' | tr '\n' ' ' | sed 's/ $//'
}

# Claus públiques autoritzades a tots els equips: professor + alumne
authorized_keys_content() {
    local f
    for f in "$AUDIT_PUB_KEY_FILE" "$SYSADMIN_PUB_KEY_FILE"; do
        if [ ! -s "$f" ]; then
            log_err "No es troba la clau pública $f"
            return 1
        fi
        cat "$f"
    done
}

# --- Pla d'adreçament -----------------------------------------------------------

# Escriu les files del pla (sense comentaris ni capçalera), separades per tabulador:
# hostname source group network ipv4 mac cpus memory_mb role
address_plan_rows() {
    [ -f "$ADDRESS_PLAN" ] || { log_err "No es troba $ADDRESS_PLAN"; return 1; }
    grep -v '^#' "$ADDRESS_PLAN" | grep -v '^[[:space:]]*$' | tail -n +2
}

# 08:00:27:1c:0a:86 -> 0800271C0A86 (format de VBoxManage)
mac_to_vbox() {
    tr -d ':' <<<"$1" | tr '[:lower:]' '[:upper:]'
}

# --- SSH ------------------------------------------------------------------------

# Opcions SSH comunes: clau personal, sense contrasenya interactiva.
ssh_base_opts() {
    printf '%s\n' -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=10 \
        -o LogLevel=ERROR -i "$SYSADMIN_PRIVATE_KEY_FILE"
}

# SSH a un template en construcció (NAT, port local). Les claus de host es
# regeneren a cada construcció: no es desen.
ssh_template() {
    local port="$1"
    shift
    local opts
    mapfile -t opts < <(ssh_base_opts)
    ssh "${opts[@]}" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -p "$port" sysadmin@127.0.0.1 "$@"
}

wait_ssh_template() {
    local port="$1" timeout="${2:-300}" elapsed=0
    while [ "$elapsed" -lt "$timeout" ]; do
        if ssh_template "$port" true 2>/dev/null; then
            return 0
        fi
        sleep 5
        elapsed=$((elapsed + 5))
    done
    return 1
}

# SSH a una màquina de la xarxa interna saltant per mikrotik0 (únic amb NAT).
# Ús: ssh_internal USUARI IP [ordre...]
# Les claus de host de la xarxa interna es desen a artifacts/build/known_hosts:
# es comproven entre execucions i s'esborren quan es reinstal·la la màquina.
ssh_internal() {
    local user="$1" ip="$2"
    shift 2
    local opts jump_cmd
    mapfile -t opts < <(ssh_base_opts)
    mkdir -p "$BUILD_DIR"
    jump_cmd="ssh ${opts[*]} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p ${JUMP_PORT} -W %h:%p sysadmin@${JUMP_HOST}"
    ssh "${opts[@]}" -o StrictHostKeyChecking=accept-new \
        -o UserKnownHostsFile="$BUILD_DIR/known_hosts" \
        -o ProxyCommand="$jump_cmd" "${user}@${ip}" "$@"
}

forget_internal_host_key() {
    [ -f "$BUILD_DIR/known_hosts" ] && ssh-keygen -R "$1" -f "$BUILD_DIR/known_hosts" >/dev/null 2>&1 || true
}
