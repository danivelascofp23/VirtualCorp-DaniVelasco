#!/bin/sh
# =============================================================================
# VirtualCorp - late_command de l'instal·lador Debian
# =============================================================================
# L'executa l'instal·lador (preseed/late_command) just abans d'apagar, amb el
# sistema nou muntat a /target i la ISO a /cdrom. Shell: busybox ash.
#
# Ús: sh /cdrom/vcorp/late_command.sh server|desktop
# =============================================================================
set -e

KIND="${1:-server}"
SRC=/cdrom/vcorp
T=/target

log() { echo "vcorp-late_command: $*"; logger -t vcorp-late_command "$*" 2>/dev/null || true; }

log "Personalitzant el template (${KIND})"

# --- 1. Accés SSH de sysadmin: clau del professor + clau personal ------------
mkdir -p "$T/home/sysadmin/.ssh"
cp "$SRC/authorized_keys" "$T/home/sysadmin/.ssh/authorized_keys"
chmod 700 "$T/home/sysadmin/.ssh"
chmod 600 "$T/home/sysadmin/.ssh/authorized_keys"
in-target chown -R sysadmin:sysadmin /home/sysadmin/.ssh

# --- 2. sudo sense contrasenya per a sysadmin (administració amb Ansible) -----
echo 'sysadmin ALL=(ALL:ALL) NOPASSWD: ALL' > "$T/etc/sudoers.d/90-vcorp-sysadmin"
chmod 440 "$T/etc/sudoers.d/90-vcorp-sysadmin"

# --- 3. SSH: només claus, sense root -----------------------------------------
cp "$SRC/sshd-vcorp.conf" "$T/etc/ssh/sshd_config.d/10-vcorp.conf"
chmod 644 "$T/etc/ssh/sshd_config.d/10-vcorp.conf"

# --- 4. Preparació per a la clonació -----------------------------------------
cp "$SRC/vcorp-clone-init.sh" "$T/usr/local/sbin/vcorp-clone-init"
cp "$SRC/vcorp-seal.sh" "$T/usr/local/sbin/vcorp-seal"
chmod 755 "$T/usr/local/sbin/vcorp-clone-init" "$T/usr/local/sbin/vcorp-seal"
cp "$SRC/vcorp-clone-init.service" "$T/etc/systemd/system/vcorp-clone-init.service"
chmod 644 "$T/etc/systemd/system/vcorp-clone-init.service"
in-target systemctl enable vcorp-clone-init.service
# Inici de sessió a la consola sèrie: deploy_equipment.sh comprova l'arrencada
# de cada clon llegint aquesta consola des de l'amfitrió.
in-target systemctl enable serial-getty@ttyS0.service

# --- 5. Identificació del template ---------------------------------------------
cp "$SRC/template-info" "$T/etc/vcorp-template"
chmod 644 "$T/etc/vcorp-template"
cp "$SRC/issue" "$T/etc/issue"
# El DHCP de construcció (NAT de VirtualBox) imposa el seu domini: es fixa el del projecte.
TEMPLATE="$(sed -n 's/^TEMPLATE=//p' "$SRC/template-info")"
DOMAIN="$(sed -n 's/^DOMAIN=//p' "$SRC/template-info")"
sed -i "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1 ${TEMPLATE}.${DOMAIN} ${TEMPLATE}/" "$T/etc/hosts"

# --- 6. GRUB: arrencada ràpida --------------------------------------------------
sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=1/' "$T/etc/default/grub"
in-target update-grub

# --- 7. APT: el template s'instal·la sense recomanats, però les instal·lacions
#        posteriors (Ansible, serveis) han de seguir el comportament de Debian.
rm -f "$T/etc/apt/apt.conf.d/00InstallRecommends"
# L'instal·lador afegeix sempre popularity-contest (encara que no es participi):
# no cal en aquests equips.
in-target apt-get purge -y popularity-contest || true

# --- 8. Objectiu d'arrencada: gràfic a l'escriptori, consola al servidor -------
if [ "$KIND" = "desktop" ]; then
    in-target systemctl set-default graphical.target
else
    in-target systemctl set-default multi-user.target
fi

log "Template personalitzat"
