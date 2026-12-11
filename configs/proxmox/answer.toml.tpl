# =============================================================================
# VirtualCorp - Fitxer de respostes de la instal·lació automàtica de Proxmox VE
# =============================================================================
# Plantilla: deploy_equipment.sh substitueix els marcadors (noms en majúscules entre dobles arroves) i l'afegeix a
# la ISO com a /answer.toml, juntament amb /auto-installer-mode.toml (mode "iso"),
# que és el que fa "proxmox-auto-install-assistant prepare-iso --fetch-from iso".
# El resultat es desa a artifacts/build/ (ignorat per Git): conté el hash de la
# contrasenya de root.
#
# Format: https://pve.proxmox.com/wiki/Automated_Installation (claus kebab-case,
# Proxmox VE 8.4 o posterior).
# =============================================================================

[global]
keyboard = "@@KEYMAP@@"
country = "@@COUNTRY@@"
fqdn = "@@FQDN@@"
mailto = "root@@@DOMAIN@@"
timezone = "@@TIMEZONE@@"
root-password-hashed = "@@ROOT_PASSWORD_HASH@@"
# Accés administratiu per clau: professor (vcorp_auditor) i alumne (sysadmin)
root-ssh-keys = [
@@ROOT_SSH_KEYS@@
]
reboot-on-error = false
# S'apaga en acabar: deploy_equipment.sh treu la ISO i l'arrenca des del disc.
reboot-mode = "power-off"

[network]
# Adreça estàtica: pve01 ha d'estar disponible abans que existeixi el DHCP.
source = "from-answer"
cidr = "@@CIDR@@"
gateway = "@@GATEWAY@@"
dns = "@@DNS@@"
# Interfície seleccionada per la MAC fixa de la NIC 1 (xarxa interna "privada")
filter.ID_NET_NAME_MAC = "*@@MAC_PLAIN@@"

[disk-setup]
# ext4 sobre LVM (amb el volum LVM-thin "local-lvm" per a les VM). Sense ZFS.
filesystem = "ext4"
disk-list = ["sda"]
