#!/usr/bin/env bash
# =========================================================
# Validació de l'activitat 1: routers MikroTik de la delegació 28
#
# S'executa a l'equip amfitrió (on hi ha VirtualBox), amb `make validate-routers`.
# Comprova:
#   1. Que existeixen mikrotik0..3 i que estan en execució.
#   2. Que només mikrotik0 té una NIC en mode NAT i que la resta de NICs
#      estan connectades a les xarxes internes previstes.
#   3. Accés SSH amb la clau personal (sysadmin) a cada router.
#   4. Que la clau del professor (vcorp_auditor.pub del repositori) està
#      autoritzada a sysadmin a cada router (es compara l'empremta).
#   5. Identitat i adreces IP de cada router segons el disseny.
#   6. Ping des de cada router als altres tres i a una IP pública; prova
#      també un nom de domini (informatiu si el router no té DNS).
#   7. Rutes apreses per RIP.
#
# mikrotik1..3 no tenen NAT (requisit): s'hi arriba per SSH fent salt
# (ProxyJump) a través de mikrotik0 (127.0.0.1:2200), que té
# /ip ssh forwarding-enabled=local.
#
# La sortida es desa a docs/evidencies/activitat-01/ com a evidència real.
# =========================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DELEGACIO=28
NET="10.${DELEGACIO}"
MGMT_PORT=2200
ROUTERS=(mikrotik0 mikrotik1 mikrotik2 mikrotik3)
EVIDENCE_DIR="${PROJECT_ROOT}/docs/evidencies/activitat-01"
EVIDENCE_FILE="${EVIDENCE_DIR}/validacio-$(date +%Y%m%d-%H%M%S).txt"

declare -A EXPECTED_NETS=(
    [mikrotik0]="nat rt0_1 dmz privada"
    [mikrotik1]="rt0_1 rt0_1 rt1_2 pl0"
    [mikrotik2]="rt1_2 rt1_2 rt2_3 pl1 pl2"
    [mikrotik3]="rt2_3 rt2_3 pl3 pl3_direccio"
)
# Adreça per on s'administra cada router (127.0.0.1 per a mikrotik0,
# adreça de l'enllaç amb el router anterior per a la resta).
declare -A MGMT_IP=(
    [mikrotik0]="127.0.0.1"
    [mikrotik1]="${NET}.0.226"
    [mikrotik2]="${NET}.0.230"
    [mikrotik3]="${NET}.0.234"
)
declare -A EXPECTED_IPS=(
    [mikrotik0]="${NET}.0.225/30 ${NET}.0.193/27 ${NET}.0.129/26"
    [mikrotik1]="${NET}.0.226/30 ${NET}.0.229/30 ${NET}.0.1/25"
    [mikrotik2]="${NET}.0.230/30 ${NET}.0.233/30 ${NET}.1.1/24 ${NET}.2.1/24"
    [mikrotik3]="${NET}.0.234/30 ${NET}.3.1/25 ${NET}.3.129/25"
)
# Adreça de cada router a l'enllaç punt a punt (destinació dels pings).
declare -A TRANSIT_IP=(
    [mikrotik0]="${NET}.0.225"
    [mikrotik1]="${NET}.0.226"
    [mikrotik2]="${NET}.0.230"
    [mikrotik3]="${NET}.0.234"
)
PUBLIC_IP=1.1.1.1
PUBLIC_NAME=mikrotik.com

FAILS=0
pass() { log_ok "$*"; }
fail() { log_err "$*"; FAILS=$((FAILS + 1)); }

mkdir -p "$EVIDENCE_DIR"
# Pantalla amb colors; fitxer d'evidència sense codis ANSI.
exec > >(tee >(sed -u 's/\x1b\[[0-9;]*m//g' > "$EVIDENCE_FILE")) 2>&1

log_info "Validació activitat 1 - delegació ${DELEGACIO} - $(date -Is)"

# ---------------------------------------------------------
# 1 i 2. Màquines virtuals i xarxes
# ---------------------------------------------------------
for vm in "${ROUTERS[@]}"; do
    if ! info="$("$VBOXMANAGE_BIN" showvminfo "$vm" --machinereadable 2>/dev/null)"; then
        fail "$vm no existeix a VirtualBox"
        continue
    fi

    state="$(grep '^VMState=' <<<"$info" | cut -d'"' -f2)"
    [[ "$state" == "running" ]] && pass "$vm en execució" || fail "$vm en estat '$state'"

    read -ra expected <<<"${EXPECTED_NETS[$vm]}"
    for i in "${!expected[@]}"; do
        nic=$((i + 1))
        mode="$(grep "^nic${nic}=" <<<"$info" | cut -d'"' -f2)"
        if [[ "${expected[$i]}" == "nat" ]]; then
            [[ "$mode" == "nat" ]] && pass "$vm NIC${nic}: NAT" || fail "$vm NIC${nic}: '$mode' (s'esperava nat)"
        else
            net="$(grep "^intnet${nic}=" <<<"$info" | cut -d'"' -f2)"
            if [[ "$mode" == "intnet" && "$net" == "${expected[$i]}" ]]; then
                pass "$vm NIC${nic}: intnet '$net'"
            else
                fail "$vm NIC${nic}: '$mode' '$net' (s'esperava intnet '${expected[$i]}')"
            fi
        fi
    done

    if [[ "$vm" != "mikrotik0" ]] && grep -q '^nic[0-9]*="nat"' <<<"$info"; then
        fail "$vm té una NIC en mode NAT (només la pot tenir mikrotik0)"
    fi
done

# ---------------------------------------------------------
# 3 a 7. Comprovacions dins de cada router
# ---------------------------------------------------------
SSH_OPTS=(
    -o BatchMode=yes
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o LogLevel=ERROR
    -o ConnectTimeout=10
    -i "$SYSADMIN_PRIVATE_KEY_FILE"
)
JUMP_CMD="ssh ${SSH_OPTS[*]} -p ${MGMT_PORT} -W %h:%p ${SSH_USER}@127.0.0.1"

ros() {
    local router="$1"; shift
    if [[ "$router" == "mikrotik0" ]]; then
        ssh "${SSH_OPTS[@]}" -p "$MGMT_PORT" "${SSH_USER}@127.0.0.1" "$@"
    else
        ssh "${SSH_OPTS[@]}" -o "ProxyCommand=${JUMP_CMD}" \
            "${SSH_USER}@${MGMT_IP[$router]}" "$@"
    fi
}

# Empremta de la clau del professor tal com la mostra RouterOS (SHA256:...)
AUDITOR_FP="$(ssh-keygen -lf "$AUDIT_PUB_KEY_FILE" | awk '{print $2}')"
SYSADMIN_FP="$(ssh-keygen -lf "$SYSADMIN_PUB_KEY_FILE" | awk '{print $2}')"
log_info "Empremta clau professor (vcorp_auditor.pub): $AUDITOR_FP"
log_info "Empremta clau personal  (vcorp_sysadmin.pub): $SYSADMIN_FP"

ping_check() {
    local router="$1" target="$2" required="$3" out
    out="$(ros "$router" "/ping $target count=3" 2>&1)"
    echo "$out" | grep -E 'sent=|timeout|failure|invalid' | sed 's/^/      /'
    if grep -Eq 'received=[1-9]' <<<"$out"; then
        pass "$router -> $target"
    elif [[ "$required" == "yes" ]]; then
        fail "$router -> $target sense resposta"
    else
        log_warn "$router -> $target sense resposta (informatiu: el router no té DNS configurat)"
    fi
}

for router in "${ROUTERS[@]}"; do
    echo
    log_info "================ $router (${MGMT_IP[$router]}) ================"

    if ! identity="$(ros "$router" "/system identity print" 2>&1)"; then
        fail "No hi ha accés SSH amb la clau personal a $router: $identity"
        continue
    fi
    pass "SSH amb la clau personal (sysadmin) a $router"
    grep -q "name: $router" <<<"$identity" \
        && pass "$router: identitat '$router'" \
        || fail "$router: identitat inesperada ($identity)"

    addrs="$(ros "$router" "/ip address print terse")"
    echo "$addrs" | sed 's/^/      /'
    for ip in ${EXPECTED_IPS[$router]}; do
        grep -q "address=${ip} " <<<"$addrs" \
            && pass "$router té $ip" \
            || fail "$router NO té $ip"
    done

    keys="$(ros "$router" "/user ssh-keys print terse")"
    echo "$keys" | sed 's/^/      /'
    grep -q "user=sysadmin.*fingerprint=${AUDITOR_FP}" <<<"$keys" \
        && pass "$router: clau del professor autoritzada a sysadmin" \
        || fail "$router: la clau del professor NO està autoritzada a sysadmin"
    grep -q "user=sysadmin.*fingerprint=${SYSADMIN_FP}" <<<"$keys" \
        && pass "$router: clau personal autoritzada a sysadmin" \
        || fail "$router: la clau personal NO està autoritzada a sysadmin"

    log_info "Rutes actives de $router"
    ros "$router" "/ip route print terse where active" | sed 's/^/      /'

    log_info "Connectivitat des de $router"
    for other in "${ROUTERS[@]}"; do
        [[ "$other" == "$router" ]] && continue
        ping_check "$router" "${TRANSIT_IP[$other]}" yes
    done
    ping_check "$router" "$PUBLIC_IP" yes
    ping_check "$router" "$PUBLIC_NAME" no
done

echo
if [[ "$FAILS" -eq 0 ]]; then
    log_ok "Totes les comprovacions han passat."
else
    log_err "$FAILS comprovacions han fallat."
fi
log_info "Evidència desada a: $EVIDENCE_FILE"
exit "$FAILS"
