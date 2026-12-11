#!/bin/sh
# =============================================================================
# VirtualCorp - Personalització dels clons enllaçats (a cada arrencada)
# =============================================================================
# Els clons enllaçats comparteixen el disc del template, i per tant també el
# seu nom de màquina. deploy_equipment.sh escriu el nom de cada clon a
# l'etiqueta DMI "chassis asset tag" de la VM (vcorp-hostname=<nom>), que el
# sistema pot llegir sense xarxa ni Guest Additions.
#
# Aquest script (servei vcorp-clone-init, abans de la xarxa i de SSH):
#   1. Posa el nom de màquina indicat a l'etiqueta DMI (si n'hi ha).
#   2. Genera claus de host SSH pròpies si no n'hi ha (el template se segella
#      sense claus, perquè cada clon tingui les seves).
# És idempotent: si no hi ha res a canviar, no canvia res.
# =============================================================================
set -eu

TAG_FILE=/sys/class/dmi/id/chassis_asset_tag
DOMAIN="$(sed -n 's/^DOMAIN=//p' /etc/vcorp-template 2>/dev/null || true)"

tag="$(cat "$TAG_FILE" 2>/dev/null || true)"
case "$tag" in
    vcorp-hostname=*) name="${tag#vcorp-hostname=}" ;;
    *) name="" ;;
esac

if [ -n "$name" ] && printf '%s' "$name" | grep -Eq '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'; then
    if [ "$(cat /etc/hostname 2>/dev/null || true)" != "$name" ]; then
        echo "$name" > /etc/hostname
        echo "vcorp-clone-init: nom de màquina canviat a '$name'"
    fi
    hostname "$name"

    fqdn="$name"
    [ -n "$DOMAIN" ] && fqdn="$name.$DOMAIN"
    if grep -q '^127\.0\.1\.1[[:space:]]' /etc/hosts; then
        sed -i "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1\t$fqdn $name/" /etc/hosts
    else
        printf '127.0.1.1\t%s %s\n' "$fqdn" "$name" >> /etc/hosts
    fi
elif [ -n "$name" ]; then
    echo "vcorp-clone-init: nom no vàlid a l'etiqueta DMI: '$name'" >&2
fi

if ! ls /etc/ssh/ssh_host_*_key >/dev/null 2>&1; then
    ssh-keygen -A
    echo "vcorp-clone-init: claus de host SSH generades"
fi
