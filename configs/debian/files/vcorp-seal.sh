#!/bin/sh
# =============================================================================
# VirtualCorp - Segella el template abans de fer-ne la instantània base
# =============================================================================
# Elimina el que ha de ser únic a cada màquina, perquè els clons enllaçats no
# comparteixin identitats:
#   - /etc/machine-id buit: systemd en genera un de nou a la primera arrencada
#     de cada clon (també el fan servir DHCP i el journal).
#   - claus de host SSH: les regenera vcorp-clone-init a cada clon.
#   - concessions DHCP, llavor aleatòria, registres i historials.
#
# Ús: sudo vcorp-seal [--poweroff]
# =============================================================================
set -eu

apt-get clean
rm -f /etc/ssh/ssh_host_*
: > /etc/machine-id
if [ -e /var/lib/dbus/machine-id ] && [ ! -L /var/lib/dbus/machine-id ]; then
    rm -f /var/lib/dbus/machine-id
fi
rm -rf /var/lib/dhcpcd/* /var/lib/dhcp/*
# DNS de la xarxa NAT de construcció: el DHCP de VirtualCorp el reescriurà.
: > /etc/resolv.conf
rm -f /var/lib/systemd/random-seed
# Les respostes de l'instal·lador poden incloure el hash de la contrasenya.
rm -rf /var/log/installer/cdebconf
journalctl --rotate >/dev/null 2>&1 || true
journalctl --vacuum-time=1s >/dev/null 2>&1 || true
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
rm -f /root/.bash_history /home/sysadmin/.bash_history
rm -rf /tmp/* /var/tmp/*
sync

if [ "${1:-}" = "--poweroff" ]; then
    systemctl poweroff
fi
