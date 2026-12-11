#_preseed_V1
# =============================================================================
# VirtualCorp - Preseed comú dels templates Debian (server i desktop)
# =============================================================================
# Plantilla: create_templates.sh substitueix els marcadors (noms en majúscules entre dobles arroves) i desa el
# resultat a artifacts/build/ (ignorat per Git), perquè hi inclou el hash de la
# contrasenya de sysadmin. Aquest fitxer no conté cap secret.
#
# La ISO modificada arrenca l'instal·lador amb:
#   auto=true priority=critical preseed/file=/cdrom/preseed.cfg
# i el directori /cdrom/vcorp de la ISO conté els fitxers que copia late_command.
# =============================================================================

### Localització ---------------------------------------------------------------
d-i debian-installer/locale string @@LOCALE@@
d-i debian-installer/language string @@LANGUAGE@@
d-i debian-installer/country string @@COUNTRY@@
d-i localechooser/supported-locales multiselect en_US.UTF-8, ca_ES.UTF-8
d-i keyboard-configuration/xkb-keymap select @@KEYMAP@@

### Xarxa (només durant la construcció: NAT de VirtualBox amb DHCP) ------------
d-i netcfg/choose_interface select auto
d-i netcfg/dhcp_timeout string 60
d-i netcfg/get_hostname string @@HOSTNAME@@
d-i netcfg/get_domain string @@DOMAIN@@
d-i netcfg/hostname string @@HOSTNAME@@
d-i netcfg/wireless_wep string
d-i hw-detect/load_firmware boolean false

### Mirror ----------------------------------------------------------------------
d-i mirror/country string manual
d-i mirror/http/hostname string @@MIRROR_HOST@@
d-i mirror/http/directory string @@MIRROR_DIR@@
d-i mirror/http/proxy string

### Comptes ---------------------------------------------------------------------
# Sense contrasenya de root: l'administració es fa amb sysadmin + sudo.
d-i passwd/root-login boolean false
d-i passwd/user-fullname string VirtualCorp sysadmin
d-i passwd/username string sysadmin
d-i passwd/user-password-crypted password @@PASSWORD_HASH@@
d-i passwd/user-default-groups string sudo adm

### Rellotge --------------------------------------------------------------------
d-i clock-setup/utc boolean true
d-i time/zone string @@TIMEZONE@@
d-i clock-setup/ntp boolean true

### Particionat (tot el disc, una sola partició + swap) -------------------------
d-i partman-auto/disk string /dev/sda
d-i partman-auto/method string regular
d-i partman-auto/choose_recipe select atomic
d-i partman-lvm/device_remove_lvm boolean true
d-i partman-md/device_remove_md boolean true
d-i partman-partitioning/confirm_write_new_label boolean true
d-i partman/choose_partition select finish
d-i partman/confirm boolean true
d-i partman/confirm_nooverwrite boolean true

### Sistema base i APT ----------------------------------------------------------
# Instal·lació lleugera: sense paquets recomanats. late_command torna a deixar
# el comportament per defecte d'APT per a les instal·lacions posteriors.
d-i base-installer/install-recommends boolean false
d-i apt-setup/cdrom/set-first boolean false
d-i apt-setup/cdrom/set-next boolean false
d-i apt-setup/cdrom/set-failed boolean false
d-i apt-setup/disable-cdrom-entries boolean true
d-i apt-setup/non-free-firmware boolean false
d-i apt-setup/services-select multiselect security, updates
popularity-contest popularity-contest/participate boolean false

### Paquets ---------------------------------------------------------------------
# Cap tasca de tasksel ("standard" inclosa): només el que es llista aquí.
tasksel tasksel/first multiselect
d-i pkgsel/run_tasksel boolean false
d-i pkgsel/include string @@PACKAGES@@
d-i pkgsel/upgrade select full-upgrade

### Carregador d'arrencada ------------------------------------------------------
d-i grub-installer/only_debian boolean true
d-i grub-installer/with_other_os boolean false
d-i grub-installer/bootdev string /dev/sda
# Consola sèrie per poder comprovar des de l'amfitrió que cada clon arrenca.
d-i debian-installer/add-kernel-opts string console=ttyS0,115200n8 console=tty0

### Personalització final i apagada --------------------------------------------
d-i preseed/late_command string sh /cdrom/vcorp/late_command.sh @@KIND@@
d-i finish-install/reboot_in_progress note
d-i cdrom-detect/eject boolean true
d-i debian-installer/exit/poweroff boolean true
