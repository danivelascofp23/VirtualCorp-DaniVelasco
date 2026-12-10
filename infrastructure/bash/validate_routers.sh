#!/usr/bin/env bash
# =========================================================
# Validació de l'activitat 1: routers MikroTik de la delegació 28
#
# S'executa a l'equip amfitrió (on hi ha VirtualBox), amb `make validate-routers`.
# Comprova:
#   1. Que existeixen mikrotik0..3 i que estan en execució.
#   2. Que només mikrotik0 té una NIC en mode NAT i que la resta de NICs
#      estan connectades a les xarxes internes previstes.
#   3. Accés SSH amb la clau personal (sysadmin) a mikrotik0 (port 2200).
#   4. Que la clau del professor (vcorp_auditor) està autoritzada a sysadmin.
#   5. Ping des de mikrotik0 a la resta de routers, a una IP pública i a un domini.
#   6. Rutes apreses per RIP a mikrotik0.
#
# La sortida es desa a docs/evidencies/activitat-01/ com a evidència real.
# Els routers mikrotik1..3 no tenen NAT (requisit), de manera que des de
# l'amfitrió només s'hi arriba a través de la consola de VirtualBox o, més
# endavant, per la VPN (activitat 3).
# =========================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DELEGACIO=28
MGMT_PORT=2200
EVIDENCE_DIR="${PROJECT_ROOT}/docs/evidencies/activitat-01"
EVIDENCE_FILE="${EVIDENCE_DIR}/validacio-$(date +%Y%m%d-%H%M%S).txt"

declare -A EXPECTED_NETS=(
    [mikrotik0]="nat rt0_1 dmz privada"
    [mikrotik1]="rt0_1 rt0_1 rt1_2 pl0"
    [mikrotik2]="rt1_2 rt1_2 rt2_3 pl1 pl2"
    [mikrotik3]="rt2_3 rt2_3 pl3 pl3_direccio"
)
ROUTER_IPS=(
    "10.${DELEGACIO}.0.226"
    "10.${DELEGACIO}.0.229"
    "10.${DELEGACIO}.0.230"
    "10.${DELEGACIO}.0.233"
    "10.${DELEGACIO}.0.234"
    "10.${DELEGACIO}.1.1"
    "10.${DELEGACIO}.3.1"
)

FAILS=0
pass() { log_ok "$*"; }
fail() { log_err "$*"; FAILS=$((FAILS + 1)); }

mkdir -p "$EVIDENCE_DIR"
exec > >(tee "$EVIDENCE_FILE") 2>&1

log_info "Validació activitat 1 - delegació ${DELEGACIO} - $(date -Is)"

# ---------------------------------------------------------
# 1 i 2. Màquines virtuals i xarxes
# ---------------------------------------------------------
for vm in mikrotik0 mikrotik1 mikrotik2 mikrotik3; do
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
# 3 a 6. Comprovacions dins de mikrotik0
# ---------------------------------------------------------
ros() {
    ssh -o BatchMode=yes \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 \
        -i "$SYSADMIN_PRIVATE_KEY_FILE" \
        -p "$MGMT_PORT" \
        "${SSH_USER}@127.0.0.1" "$@"
}

if ros "/system identity print" >/dev/null 2>&1; then
    pass "SSH amb la clau personal (sysadmin) a mikrotik0"
else
    fail "No hi ha accés SSH amb $SYSADMIN_PRIVATE_KEY_FILE a mikrotik0:${MGMT_PORT}"
    log_info "Resultat: $FAILS comprovacions fallides. Evidència: $EVIDENCE_FILE"
    exit 1
fi

echo; log_info "Adreces IP de mikrotik0"
ros "/ip address print"

echo; log_info "Claus SSH autoritzades"
keys="$(ros "/user ssh-keys print detail")"
echo "$keys"
grep -q "vcorp_auditor@virtualcorp" <<<"$keys" \
    && pass "Clau del professor (vcorp_auditor) autoritzada a sysadmin" \
    || fail "La clau del professor (vcorp_auditor) NO està autoritzada"
grep -q "vcorp_sysadmin@virtualcorp" <<<"$keys" \
    && pass "Clau personal (vcorp_sysadmin) autoritzada a sysadmin" \
    || fail "La clau personal (vcorp_sysadmin) NO està autoritzada"

echo; log_info "Rutes (RIP inclòs)"
ros "/ip route print"

ping_from_r0() {
    local target="$1" out
    out="$(ros "/ping $target count=3" 2>&1)"
    echo "$out"
    if grep -Eq 'received=[1-9]' <<<"$out"; then
        pass "mikrotik0 -> $target"
    else
        fail "mikrotik0 -> $target sense resposta"
    fi
}

echo; log_info "Connectivitat des de mikrotik0"
for ip in "${ROUTER_IPS[@]}"; do
    ping_from_r0 "$ip"
done
ping_from_r0 1.1.1.1
ping_from_r0 mikrotik.com

echo
if [[ "$FAILS" -eq 0 ]]; then
    log_ok "Totes les comprovacions automàtiques han passat."
else
    log_err "$FAILS comprovacions han fallat."
fi
log_info "Evidència desada a: $EVIDENCE_FILE"
log_info "Pendent manual: ping des de mikrotik1..3 (consola VirtualBox) i accés amb la clau del professor."
exit "$FAILS"
