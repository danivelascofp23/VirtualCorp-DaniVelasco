#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - prova del client WireGuard (activitat 3)
# =============================================================================
# Importa el fitxer del client a /etc/wireguard, activa el túnel al node de
# control, fa les proves i el torna a desactivar.
# Cal root només per a wg-quick, wg i ip; els ping/SSH de prova s'executen
# com l'usuari que ha cridat sudo (amb la seva clau ~/.ssh/vcorp_sysadmin).
#
# Ús (des de l'arrel del repositori):
#   sudo automation/ansible/tests/test_vpn_client.sh [client]   (per defecte, admin01)
#
# Desa la sortida a docs/evidencies/activitat-03/vpn-client-<data>.txt
# La clau privada no s'hi escriu mai ("wg show" la mostra com a "(hidden)").
# =============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CLIENT="${1:-admin01}"
IFACE="vcorp-${CLIENT}"
CONF="$REPO/artifacts/vpn/${IFACE}.conf"
# El perfil AppArmor de wg-quick a Ubuntu només li deixa llegir /etc/wireguard:
# el fitxer s'hi importa (root, 0600) i el túnel s'activa pel nom.
SYS_CONF="/etc/wireguard/${IFACE}.conf"
RUN_USER="${SUDO_USER:-}"

# Destins (delegació 28)
WG_SERVER=10.28.10.1
AUTHORIZED=(
    "10.28.0.129 mikrotik0 (privada)"
    "10.28.0.133 pve01 (privada)"
    "10.28.0.193 mikrotik0 (dmz)"
    "10.28.0.226 mikrotik1 (enllaç rt0_1)"
    "10.28.0.230 mikrotik2 (enllaç rt1_2)"
    "10.28.0.234 mikrotik3 (enllaç rt2_3)"
)
# Segments NO autoritzats: no són a AllowedIPs. Per provar el tallafoc es
# simula un client manipulat que els hi afegeix.
UNAUTHORIZED=(
    "10.28.0.0/25 10.28.0.1 mikrotik1 (pl0)"
    "10.28.3.128/25 10.28.3.129 mikrotik3 (pl3_direccio)"
)
INTERNET_IP=1.1.1.1

[ "$(id -u)" -eq 0 ] || { echo "Executeu-lo amb sudo." >&2; exit 1; }
[ -n "$RUN_USER" ] && [ "$RUN_USER" != root ] || { echo "Executeu-lo amb sudo des del vostre usuari." >&2; exit 1; }
[ -f "$CONF" ] || { echo "No existeix $CONF: executeu abans playbooks/configure_wireguard.yml" >&2; exit 1; }
command -v wg-quick >/dev/null || { echo "Falta wireguard-tools." >&2; exit 1; }

USER_HOME="$(getent passwd "$RUN_USER" | cut -d: -f6)"
KEY="$USER_HOME/.ssh/vcorp_sysadmin"
EVID_DIR="$REPO/docs/evidencies/activitat-03"
OUT="$EVID_DIR/vpn-client-$(date +%Y%m%d-%H%M%S).txt"
mkdir -p "$EVID_DIR"
: > "$OUT"
chown "$RUN_USER": "$OUT"
OKS=0
FAILS=0

log() { echo "$*" | tee -a "$OUT"; }
as_user() { sudo -u "$RUN_USER" -H -- "$@"; }
SSH_OPTS=(-i "$KEY" -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR
          -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
ros() {  # ordre a mikrotik0 pel port SSH de gestió (fora del túnel)
    as_user ssh "${SSH_OPTS[@]}" -p 2200 sysadmin+cet1024w@127.0.0.1 "$1" 2>/dev/null | tr -d '\r'
}
# expect ok|fail DESCRIPCIÓ ORDRE...: executa l'ordre i compara amb el resultat esperat
expect() {
    local want="$1" desc="$2" out rc
    shift 2
    out="$("$@" 2>&1)"; rc=$?
    if { [ "$want" = ok ] && [ "$rc" -eq 0 ]; } || { [ "$want" = fail ] && [ "$rc" -ne 0 ]; }; then
        log "  [OK]    $desc"
        OKS=$((OKS + 1))
    else
        log "  [FALLA] $desc (rc=$rc)"
        FAILS=$((FAILS + 1))
    fi
    [ -n "$out" ] && echo "$out" | sed 's/^/          | /' | head -6 >> "$OUT"
}
section() { log ""; log "=== $* ==="; }

tunnel_up() { wg-quick up "$IFACE" 2>&1; }
tunnel_down() { ip link show "$IFACE" >/dev/null 2>&1 && wg-quick down "$IFACE" >/dev/null 2>&1; true; }
handshake_age() {  # segons des de l'últim handshake (o buit)
    local t
    t="$(wg show "$IFACE" latest-handshakes 2>/dev/null | awk '{print $2}')"
    [ -n "$t" ] && [ "$t" -gt 0 ] && echo $(( $(date +%s) - t ))
}
wait_handshake() {
    local i
    for i in $(seq 1 20); do
        ping -c1 -W1 "$WG_SERVER" >/dev/null 2>&1
        [ -n "$(handshake_age)" ] && return 0
        sleep 1
    done
    return 1
}

log "Prova del client WireGuard '$CLIENT' - $(date '+%F %T')"
log "Fitxer: artifacts/vpn/${IFACE}.conf (no versionat)"
trap tunnel_down EXIT
tunnel_down
install -d -m 700 /etc/wireguard
install -m 600 -o root -g root "$CONF" "$SYS_CONF"
log "Importat a $SYS_CONF (root, 0600)"

section "1. Activació i handshake"
log "  \$ wg-quick up ${IFACE}"
if ! up_out="$(tunnel_up)"; then
    echo "$up_out" | sed 's/^/          | /' | tee -a "$OUT"
    log "  [FALLA] wg-quick up ${IFACE}: no s'ha pogut activar el túnel; no es fan la resta de proves."
    exit 1
fi
echo "$up_out" | sed 's/^/          | /' >> "$OUT"
log "  [OK]    wg-quick up ${IFACE}"
OKS=$((OKS + 1))
if ! wait_handshake; then
    log "  [FALLA] sense handshake amb mikrotik0 en 20 s: reviseu l'endpoint, el port UDP i el reenviament de VirtualBox."
    wg show "$IFACE" | sed 's/^/    /' | tee -a "$OUT"
    exit 1
fi
log "  [OK]    handshake amb mikrotik0 (via 127.0.0.1:51820 -> NAT de VirtualBox)"
OKS=$((OKS + 1))
log "  Estat al client (wg show):"
wg show "$IFACE" | sed 's/^/    /' | tee -a "$OUT" >/dev/null
log "  Estat del peer a RouterOS:"
ros '/interface wireguard peers print detail where comment~"vcorp-wg"' | grep -E ';;;|allowed-address|current-endpoint|last-handshake|rx=' | sed 's/^/    /' | tee -a "$OUT" >/dev/null

section "2. Túnel dividit: rutes del client"
log "  Rutes per ${IFACE}:"
ip route show dev "$IFACE" | sed 's/^/    /' | tee -a "$OUT" >/dev/null
expect ok "Internet ($INTERNET_IP) surt directament, no pel túnel" \
    bash -c "! ip route get $INTERNET_IP | grep -q 'dev $IFACE'"
expect ok "ping a Internet ($INTERNET_IP) sense passar per la VPN" ping -c2 -W2 "$INTERNET_IP"

section "3. Accés als segments autoritzats"
expect ok "ping a mikrotik0 pel túnel ($WG_SERVER)" ping -c2 -W2 "$WG_SERVER"
for entry in "${AUTHORIZED[@]}"; do
    ip="${entry%% *}"
    expect ok "ping a ${entry#* } ($ip)" ping -c2 -W2 "$ip"
done
expect ok "SSH directe a pve01 com a root (sense saltar per mikrotik0)" \
    as_user ssh "${SSH_OPTS[@]}" root@10.28.0.133 'hostname -f'
expect ok "SSH directe a mikrotik3 (10.28.0.234) pel túnel" \
    as_user ssh "${SSH_OPTS[@]}" sysadmin+cet1024w@10.28.0.234 ':put [/system identity get name]'

section "4. Segments NO autoritzats"
for entry in "${UNAUTHORIZED[@]}"; do
    read -r net ip _ <<<"$entry"
    expect ok "$net no és a AllowedIPs: $ip no va pel túnel" \
        bash -c "! ip route get $ip | grep -q 'dev $IFACE'"
done
log "  Simulació d'un client manipulat que afegeix aquests segments al túnel:"
peer="$(wg show "$IFACE" peers | head -1)"
allowed="$(wg show "$IFACE" allowed-ips | awk '{$1=""; print}' | xargs | tr ' ' ',')"
extra="$(printf '%s\n' "${UNAUTHORIZED[@]}" | awk '{print $1}' | paste -sd,)"
wg set "$IFACE" peer "$peer" allowed-ips "${allowed},${extra}"
for entry in "${UNAUTHORIZED[@]}"; do
    read -r net ip _ <<<"$entry"
    ip route add "$net" dev "$IFACE" 2>/dev/null
done
drops_before="$(ros ':put [/ip firewall filter get [find where comment~"descarta la resta del tunel .forward"] packets]')"
for entry in "${UNAUTHORIZED[@]}"; do
    read -r net ip desc <<<"$entry"
    expect fail "ping a $desc ($ip) pel túnel: el tallafoc de mikrotik0 el descarta" ping -c2 -W2 "$ip"
done
drops_after="$(ros ':put [/ip firewall filter get [find where comment~"descarta la resta del tunel .forward"] packets]')"
expect ok "la regla 'descarta la resta del tunel (forward)' ha comptat els paquets (${drops_before:-?} -> ${drops_after:-?})" \
    test "${drops_after:-0}" -gt "${drops_before:-0}"
expect fail "port 8291 (Winbox) de mikrotik0 des del túnel: descartat a input" \
    timeout 4 bash -c "exec 3<>/dev/tcp/$WG_SERVER/8291"

section "5. Desactivació i reactivació"
expect ok "wg-quick down ${IFACE}" bash -c "wg-quick down '$IFACE' >/dev/null 2>&1"
expect fail "sense túnel, pve01 (10.28.0.133) no és accessible directament" ping -c2 -W2 10.28.0.133
expect ok "wg-quick up ${IFACE} (reactivació)" tunnel_up
expect ok "nou handshake" wait_handshake
expect ok "ping a pve01 (10.28.0.133) després de reactivar" ping -c2 -W2 10.28.0.133

section "6. Regles de tallafoc de mikrotik0 (comptadors)"
ros '/ip firewall filter print stats where comment~"vcorp-wg"' | sed 's/^/    /' | tee -a "$OUT" >/dev/null

tunnel_down
log ""
log "Túnel desactivat en acabar."
if [ "$FAILS" -eq 0 ]; then
    log "RESULTAT: $OKS comprovacions correctes, cap error."
else
    log "RESULTAT: $FAILS comprovacions han fallat ($OKS correctes)."
fi
log "Evidència: ${OUT#"$REPO"/}"
[ "$FAILS" -eq 0 ]
