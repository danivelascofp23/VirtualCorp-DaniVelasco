#!/usr/bin/env bash
# =============================================================================
# VirtualCorp - Informe d'un template Debian (s'executa DINS del template)
# =============================================================================
# create_templates.sh l'executa per SSH abans de segellar el template:
#   ssh ... 'bash -s' -- server|desktop < template_report.sh
# Escriu un informe llegible i acaba amb codi 1 si algun requisit falla.
# =============================================================================
set -u
KIND="${1:-server}"
FAILS=0

ok()   { echo "  [OK]    $*"; }
fail() { echo "  [FALLA] $*"; FAILS=$((FAILS + 1)); }
section() { echo; echo "## $*"; }

has_pkg() {
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null)" = "installed" ]
}

section "Template"
cat /etc/vcorp-template
echo "Debian: $(cat /etc/debian_version)   Nucli: $(uname -r)"
echo "Nom de màquina: $(hostname)"

section "Usuari sysadmin i sudo"
id sysadmin && ok "existeix l'usuari sysadmin" || fail "no existeix l'usuari sysadmin"
sudo -n true 2>/dev/null && ok "sudo sense contrasenya" || fail "sudo demana contrasenya"
if sudo -n grep -q '^root:[!*]' /etc/shadow; then ok "root sense contrasenya (compte bloquejat)"; else fail "root té contrasenya"; fi

section "Claus SSH autoritzades a sysadmin"
ssh-keygen -lf "$HOME/.ssh/authorized_keys"
grep -q 'vcorp_auditor@virtualcorp' "$HOME/.ssh/authorized_keys" && ok "clau del professor (vcorp_auditor)" || fail "falta la clau del professor"
[ "$(grep -c '^ssh-' "$HOME/.ssh/authorized_keys")" -ge 2 ] && ok "clau personal de l'alumne" || fail "falta la clau personal"
sudo -n sshd -T 2>/dev/null | grep -E '^(permitrootlogin|passwordauthentication|pubkeyauthentication) '

section "Xarxa: configuració per DHCP"
grep -v '^#' /etc/network/interfaces | grep -v '^$'
if grep -Eq '^iface [a-z0-9]+ inet dhcp' /etc/network/interfaces; then ok "interfície principal en mode DHCP"; else fail "la interfície principal no fa DHCP"; fi
ip -4 -brief address show scope global

section "Preparació per a la clonació"
for unit in vcorp-clone-init.service serial-getty@ttyS0.service ssh.service; do
    state="$(sudo -n systemctl is-enabled "$unit" 2>/dev/null)"
    [ "$state" = "enabled" ] && ok "$unit: $state" || fail "$unit: $state"
done
grep -o 'console=[^ ]*' /proc/cmdline | tr '\n' ' '; echo
sudo -n systemctl is-active vcorp-clone-init.service >/dev/null && ok "vcorp-clone-init s'executa a l'arrencada" || fail "vcorp-clone-init no s'ha executat"

section "Paquets"
echo "Paquets instal·lats: $(dpkg-query -W -f='${db:Status-Status}\n' | grep -c '^installed$')"
REQUIRED="openssh-server sudo python3 ca-certificates"
FORBIDDEN="firefox-esr firefox chromium libreoffice-core libreoffice-common thunderbird popularity-contest"
if [ "$KIND" = "desktop" ]; then
    REQUIRED="$REQUIRED xserver-xorg-core lxqt-core lxqt-panel lxqt-session sddm falkon"
else
    FORBIDDEN="$FORBIDDEN xserver-xorg-core xwayland lxqt-core sddm gdm3 lightdm"
fi
for p in $REQUIRED; do
    has_pkg "$p" && ok "instal·lat: $p ($(dpkg-query -W -f='${Version}' "$p"))" || fail "falta: $p"
done
for p in $FORBIDDEN; do
    has_pkg "$p" && fail "no hauria d'estar instal·lat: $p" || ok "no instal·lat: $p"
done

section "Arrencada"
echo "Objectiu per defecte: $(sudo -n systemctl get-default)"
if [ "$KIND" = "desktop" ]; then
    [ "$(sudo -n systemctl get-default)" = "graphical.target" ] && ok "arrenca en mode gràfic" || fail "no arrenca en mode gràfic"
    sudo -n systemctl is-active sddm >/dev/null && ok "sddm actiu" || fail "sddm no està actiu"
else
    [ "$(sudo -n systemctl get-default)" = "multi-user.target" ] && ok "arrenca sense entorn gràfic" || fail "l'objectiu no és multi-user"
fi
failed_units="$(sudo -n systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')"
[ -z "$failed_units" ] && ok "cap servei en error" || fail "serveis en error: $failed_units"

section "Disc"
df -h / | tail -n 1

echo
if [ "$FAILS" -eq 0 ]; then
    echo "RESULTAT: template '$KIND' correcte"
else
    echo "RESULTAT: $FAILS comprovacions fallides"
fi
exit "$([ "$FAILS" -eq 0 ] && echo 0 || echo 1)"
