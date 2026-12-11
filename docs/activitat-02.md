# Activitat 2 · Templates i desplegament de la infraestructura (delegació 28)

Delegació: **28** · Rang: **10.28.0.0/16** · Dominis: `danivelascofp23.lan` (intern) i
`danivelascofp23.com` (DMZ) · Responsable: Dani Velasco

Resum: dos templates Debian 13 creats de manera desatesa (server i desktop), 19 equips
desplegats com a **clons enllaçats** d'aquests templates i **pve01** instal·lat amb
Proxmox VE 9.2 de manera desatesa i amb virtualització niada. Tot s'executa amb dos
targets del Makefile i sense cap intervenció manual:

```bash
make create_templates     # fase 1: templates Debian
make deploy_equipment     # fase 2: clons enllaçats + pve01
make validate-equipment   # comprovacions i evidències
```

## 1. Disseny de xarxa actualitzat

El PDF del disseny lògic i físic, adaptat a aquesta activitat, és
[`docs/disseny-xarxa-delegacio28.pdf`](disseny-xarxa-delegacio28.pdf). Es genera amb
`python3 docs/disseny-xarxa/genera_pdf.py` a partir de `configs/address-plan.tsv`, de
manera que el document i el codi fan servir el mateix inventari. Recull els canvis
respecte del disseny original (routers MikroTik, servidors pve01/dbsrv/infosrv/websrv,
supressió del taller de sistemes 10.0.2.0/24, tres equips de direcció, DHCP a tots els
equips), els segments, els enllaços, l'inventari i les topologies física i lògica.

### Correspondència entre màquines i xarxes internes

| Xarxa interna | Subxarxa | Passarel·la | Equips |
| --- | --- | --- | --- |
| `dmz` | 10.28.0.192/27 | mikrotik0 .193 | websrv (.197) |
| `privada` | 10.28.0.128/26 | mikrotik0 .129 | **pve01 (.133, estàtica)**, dbsrv (.134), infosrv (.135) |
| `pl0` | 10.28.0.0/25 | mikrotik1 .1 | printer0 (.65), conserge1-2 (.10-.11), expo1-4 (.33-.36) |
| `pl1` | 10.28.1.0/24 | mikrotik2 .1 | printer1 (.65), pc-pl1-01 (pool) |
| `pl2` | 10.28.2.0/24 | mikrotik2 .1 | printer2 (.65), pc-pl2-01 (pool) |
| `pl3` | 10.28.3.0/25 | mikrotik3 .1 | printer3 (.65), pc-pl3-01 (pool) |
| `pl3_direccio` | 10.28.3.128/25 | mikrotik3 .129 | director1-3 (.130-.132) |
| `rt0_1`, `rt1_2`, `rt2_3` | /30 | — | només routers (activitat 1) |

Totes les interfícies dels equips són *Internal Network*. **Només mikrotik0 (router0)
té NAT.** Les adreces de la taula són les previstes: excepte pve01, tots els equips fan
DHCP i les rebran per reserva quan es desplegui Kea (activitat DHCP). Cada equip té una
**MAC fixa** (`08:00:27:1c:<segment>:<darrer octet de la IP en hex>`) perquè les
reserves no depenguin de MAC aleatòries.

## 2. Estructura i fitxers

| Fitxer | Funció |
| --- | --- |
| `configs/versions.conf` | Versions, noms, URL i SHA256 de les ISO (Debian 13.7.0 i Proxmox VE 9.2-1). Font única. |
| `configs/address-plan.tsv` | Pla d'adreçament i inventari: nom, origen (server/desktop/proxmox), grup, xarxa, IP, MAC, CPU, RAM, rol. |
| `configs/debian/preseed.cfg.tpl` | Preseed comú dels dos templates (marcadors que omple l'script). |
| `configs/debian/packages-{server,desktop}.list` | Paquets de cada template. |
| `configs/debian/files/` | Fitxers que la ISO porta a `/cdrom/vcorp`: `late_command.sh`, servei `vcorp-clone-init`, `vcorp-seal`, configuració SSH, `/etc/issue`. |
| `configs/proxmox/answer.toml.tpl` | Fitxer de respostes de l'instal·lador automàtic de Proxmox VE. |
| `infrastructure/bash/create_templates.sh` | Fase 1 (`make create_templates`). |
| `infrastructure/bash/deploy_equipment.sh` | Fase 2 (`make deploy_equipment`). |
| `infrastructure/bash/proxmox_lib.sh` | Preparació de la ISO de Proxmox i instal·lació de pve01. |
| `infrastructure/bash/vm_lib.sh` | Funcions comunes: VMs, descàrrega i verificació d'ISO, plantilles, SSH. |
| `infrastructure/bash/validate_equipment.sh` | Validació (`make validate-equipment`). |
| `infrastructure/bash/delete_equipment.sh` | `make delete-equipment` / `make delete-templates`. |
| `infrastructure/bash/remote/template_report.sh` | Informe que s'executa dins de cada template en construir-lo. |

Els secrets no es versionen: `DEBIAN_SYSADMIN_PASSWORD` (consola de `sysadmin` als
Debian) i `PVE_ROOT_PASSWORD` (root de pve01) són a `.env` (permisos 600). Els fitxers
generats que contenen els seus hashos (preseed, `answer.toml`, ISO modificades) es creen
a `artifacts/build/` (ignorat per Git) i s'esborren en acabar.

## 3. Versions fixades de les ISO

| Imatge | Fitxer | URL | SHA256 |
| --- | --- | --- | --- |
| Debian 13.7.0 amd64 netinst | `debian-13.7.0-amd64-netinst.iso` | `https://cdimage.debian.org/cdimage/archive/13.7.0/amd64/iso-cd/` | `a7ef94ac…6167e355` |
| Proxmox VE 9.2-1 | `proxmox-ve_9.2-1.iso` | `https://download.proxmox.com/iso/` | `4e88fe41…73ef2c6c` |

Les variables són a `configs/versions.conf`. Els scripts no busquen mai "la darrera
versió": descarreguen la ISO de la URL fixada només si no hi és (`artifacts/images/iso/`)
i n'acaben comprovant la suma SHA256 oficial. Si la descàrrega o la suma fallen,
s'aturen i expliquen què cal revisar; no canvien de versió.

**Incidència:** la URL de Debian de l'enunciat
(`https://cdimage.debian.org/debian-cd/13.7.0/...`) retorna **404**. Causa: s'ha publicat
Debian 13.8.0 i Debian ha mogut la 13.7.0 a l'arxiu oficial
(`cdimage/archive/13.7.0`). S'ha comprovat que la imatge de l'arxiu té la mateixa
SHA256 que la publicada (`SHA256SUMS` oficial) i s'ha actualitzat només la URL, mantenint
la versió 13.7.0.

**Versió de la ISO i versió instal·lada.** La ISO fixada (13.7.0) és la de l'instal·lador.
La *netinst* baixa els paquets del mirall oficial (`deb.debian.org`) i el preseed fa
`full-upgrade`, de manera que els templates queden amb les darreres actualitzacions de
Debian 13 (els informes mostren `Debian: 13.8`). Així els templates tenen els pegats de
seguretat; el que es manté fix i reproduïble és el procés i la imatge d'instal·lació.

### Actualitzacions controlades

Per canviar una versió (p. ex. Debian 13.8.0): branca pròpia (`update/debian-13.8.0`),
canviar `configs/versions.conf` (versió, URL i SHA256 oficial), `make create_templates`
en un entorn de proves, `make deploy_equipment` i `make validate-equipment`, i integrar a
`main` només si tot és correcte. Els noms dels templates inclouen la versió major
(`tpl-debian13-*`): un canvi de versió major crea templates nous i no trenca els clons
enllaçats que depenen dels actuals.

## 4. Fase 1: templates Debian (`make create_templates`)

| | `tpl-debian13-server` | `tpl-debian13-desktop` |
| --- | --- | --- |
| Ús | Servidors del CPD i de la DMZ, impressores | Equips de les plantes, consergeria, expositors |
| Paquets (a més del sistema base) | openssh-server, sudo, dbus, libpam-systemd, systemd-timesyncd, python3, ca-certificates, curl | Els del server + xorg, lxqt-core, sddm, falkon, qterminal, breeze-icon-theme |
| Entorn gràfic | No (`multi-user.target`) | LXQt amb SDDM (`graphical.target`) |
| No instal·lat | Cap servidor gràfic, Firefox, ofimàtica, popularity-contest | Firefox, ofimàtica, popularity-contest |
| Disc (dinàmic) | 20 GB | 25 GB |

Procediment de l'script, per a cada template:

1. Descarrega (si cal) i verifica la ISO de Debian.
2. Genera una ISO desatesa amb `xorriso` a partir de l'original, sense desmuntar-la:
   hi afegeix `/preseed.cfg`, el directori `/vcorp` i substitueix el menú d'arrencada
   (isolinux per BIOS i GRUB per UEFI) per una entrada única amb
   `auto=true priority=critical preseed/file=/cdrom/preseed.cfg`.
3. Crea la VM (NAT només durant la construcció, port SSH local 2290/2291, consola sèrie
   a un fitxer) i l'arrenca: l'instal·lador Debian fa tota la instal·lació amb el preseed
   i s'apaga sol.
4. El `late_command` del preseed configura el sistema instal·lat:
   - `sysadmin` amb la clau del professor (`configs/ssh/vcorp_auditor.pub`) i la clau
     personal (`vcorp_sysadmin.pub`) a `authorized_keys`, i sudo sense contrasenya;
   - SSH només amb clau i sense root (`/etc/ssh/sshd_config.d/10-vcorp.conf`);
   - servei `vcorp-clone-init` i script `vcorp-seal` (vegeu més avall);
   - consola sèrie (`console=ttyS0`, getty a ttyS0) i GRUB amb 1 s d'espera.
   La interfície de xarxa queda en **DHCP** (`iface enp0s3 inet dhcp`).
5. Arrenca el template, hi entra per SSH amb la clau personal i executa
   `remote/template_report.sh`, que comprova usuari, claus, sudo, DHCP, paquets
   obligatoris i prohibits, objectiu d'arrencada i serveis. L'informe es desa a
   `docs/evidencies/activitat-02/template-<nom>.txt`; si alguna cosa falla, s'atura.
6. **Segella** el template (`vcorp-seal`): buida `/etc/machine-id`, esborra les claus
   de host SSH, les concessions DHCP, els registres i les respostes de l'instal·lador.
7. Treu la interfície NAT (nic1 desconnectada) i fa la instantània **`base`**.

Idempotència: si un template ja té la instantània `base`, no es torna a crear.

### Preparació per a la clonació

Els clons enllaçats comparteixen el disc del template. Per evitar identitats
duplicades:

- `/etc/machine-id` buit: systemd en genera un de nou a la primera arrencada de cada clon.
- Claus de host SSH: `vcorp-clone-init` les genera a la primera arrencada.
- Nom de màquina: `deploy_equipment.sh` escriu `vcorp-hostname=<nom>` a l'etiqueta DMI
  *chassis asset tag* de cada VM (`VBoxInternal/Devices/pcbios/0/Config/DmiChassisAssetTag`).
  `vcorp-clone-init` la llegeix de `/sys/class/dmi/id/chassis_asset_tag` abans que
  arrenqui la xarxa i posa el nom a `/etc/hostname` i `/etc/hosts`. No calen Guest
  Additions ni xarxa, i el client DHCP ja envia el nom correcte.

## 5. Fase 2: desplegament (`make deploy_equipment`)

`deploy_equipment.sh` llegeix `configs/address-plan.tsv` i, per a cada equip:

- **server/desktop:** `VBoxManage clonevm <template> --snapshot base --options link`
  (clon enllaçat), amb el nom, el grup (`/VirtualCorp/Servers`, `/Printers`, `/Desktops`),
  les vCPU i la RAM del pla; NIC 1 a la xarxa interna del pla amb la MAC fixa, sense cap
  altra NIC; etiqueta DMI amb el nom.
- **proxmox (pve01):** instal·lació específica (apartat 6).

Després arrenca cada clon (4 alhora), espera que la consola sèrie mostri
`<nom> login:` (arrencada completa amb el nom de màquina propi) i l'atura amb ACPI.
Els clons queden aturats per no consumir memòria; pve01 queda engegat. Si un equip ja
existeix, no es torna a clonar: només se li torna a aplicar la configuració.

## 6. Instal·lació desatesa de pve01 (Proxmox VE)

pve01 no surt de cap template. S'instal·la des de la ISO oficial amb l'**instal·lador
automàtic de Proxmox VE**:

- `configs/proxmox/answer.toml.tpl` → `/answer.toml`: teclat `es`, zona horària,
  `fqdn = pve01.danivelascofp23.lan`, `root-password-hashed` (hash de
  `PVE_ROOT_PASSWORD`), **`root-ssh-keys`** amb la clau del professor i la personal
  (mecanisme de Proxmox per a l'accés administratiu), xarxa estàtica (`10.28.0.133/26`,
  passarel·la `10.28.0.129`, DNS provisional `1.1.1.1` fins que existeixi dns01) amb la
  interfície seleccionada per la MAC (`filter.ID_NET_NAME_MAC`), disc `ext4` (LVM amb
  `local-lvm` LVM-thin; **sense ZFS**) i `reboot-mode = "power-off"`.
- `/auto-installer-mode.toml` amb `mode = "iso"`: el GRUB de la ISO detecta aquest
  fitxer i arrenca sol *Install Proxmox VE (Automated)*.

Aquests dos fitxers són exactament els que hi afegeix l'eina oficial
`proxmox-auto-install-assistant prepare-iso --fetch-from iso`, i s'hi afegeixen amb la
mateixa ordre `xorriso` que fa servir l'eina (conservant l'UUID de la ISO). Així no cal
afegir el repositori de Proxmox a l'amfitrió.

Configuració de la VM pve01:

| Paràmetre | Valor |
| --- | --- |
| vCPU / RAM | 4 / 8192 MB (l'script no permet més de la meitat de CPU o RAM de l'amfitrió) |
| Disc | 64 GB VDI dinàmic (ext4 + LVM-thin) |
| Virtualització | VT-x/AMD-V, *nested paging* i **`--nested-hw-virt on`**, aplicat per l'script abans d'arrencar |
| Xarxa | NIC 1 a `privada`, MAC 08:00:27:1c:0a:85, mode promiscu `allow-all` (el bridge `vmbr0` de Proxmox ha de deixar passar les MAC dels contenidors de les activitats següents) |
| Accés | `root` amb clau (professor i alumne); web a `https://10.28.0.133:8006` |

Seqüència: preparar la ISO → crear la VM → instal·lació automàtica (s'apaga sola) →
treure la ISO → arrencar des del disc → esperar SSH (saltant per mikrotik0, únic equip
amb NAT) → marcar la VM com a instal·lada (`VirtualCorp/Installed`).

## 7. Accés SSH

| Equips | Usuari | Claus autoritzades | Mecanisme |
| --- | --- | --- | --- |
| Tots els Debian (servers, impressores, desktops) | `sysadmin` (sudo sense contrasenya) | `vcorp_auditor` (professor) + `vcorp_sysadmin` (alumne) | `late_command` del preseed: heretat del template pels clons |
| pve01 | `root` | `vcorp_auditor` + `vcorp_sysadmin` | `root-ssh-keys` de l'`answer.toml` |

Accés des de l'amfitrió (cap equip té NAT): saltant per mikrotik0. Amb el bloc
`~/.ssh/config` del README:

```bash
ssh vcorp-pve01                        # root@10.28.0.133 via mikrotik0
ssh -L 8006:10.28.0.133:8006 vcorp-mikrotik0   # web de Proxmox a https://localhost:8006
```

Els clons encara no tenen adreça IPv4 (no hi ha servidor DHCP fins a l'activitat
corresponent); els de la xarxa `privada` s'hi poden provar des de pve01 per IPv6
d'enllaç local, com fa la validació.

## 8. Validació (`make validate-equipment`)

`validate_equipment.sh` fa aquestes comprovacions i desa la sortida a
`docs/evidencies/activitat-02/validacio-<data>.txt` (es poden fer només algunes:
`validate_equipment.sh pve clone_ssh`):

| Bloc | Què comprova |
| --- | --- |
| `templates` | Els dos templates existeixen, tenen la instantània `base`, no tenen cap NIC amb NAT i el seu informe de construcció és correcte. |
| `equipment` | Cada equip del pla existeix amb el grup, les vCPU, la RAM, la xarxa interna i la MAC previstes i cap altra NIC. Els clons són **enllaçats** (el disc pare és el del template) i tenen l'etiqueta DMI amb el nom. pve01 té `nested-hw-virt` i el mode promiscu. |
| `no_nat` | De totes les VM del grup `/VirtualCorp`, només mikrotik0 té una interfície NAT (o pont). |
| `pve` | Per SSH com a root amb la clau personal: FQDN, IP estàtica a `vmbr0`, passarel·la, versió de Proxmox, arrel ext4, emmagatzematge `local-lvm` LVM-thin, flags `svm`/`vmx`, `/dev/kvm`, mòduls KVM, una VM QEMU de prova amb `-accel kvm`, les dues claus a `root`, i ping als quatre routers i a 1.1.1.1. |
| `clone_ssh` | Arrenca dbsrv, el troba des de pve01 per IPv6 d'enllaç local (encara no hi ha servidor DHCP) i hi entra per SSH com a `sysadmin` amb la clau personal (mikrotik0 → pve01 → dbsrv): nom de màquina propi, clau del professor, interfície en DHCP i sudo. |

A més, en construir cada template se'n desa l'informe a
`docs/evidencies/activitat-02/template-tpl-debian13-{server,desktop}.txt`, i
`make deploy_equipment` comprova que cada clon arrenca fins a l'inici de sessió amb el
seu propi nom.

### Resultats (11/12/2026)

Evidències a `docs/evidencies/activitat-02/`:

| Fitxer | Contingut |
| --- | --- |
| `template-tpl-debian13-server.txt` | Informe del template server: Debian 13.8, 227 paquets, tot correcte. |
| `template-tpl-debian13-desktop.txt` | Informe del template desktop: 538 paquets, LXQt, SDDM i Falkon, sense Firefox ni ofimàtica, tot correcte. |
| `conserge1-sddm.png` | Captura d'un clon desktop: inici de sessió gràfic SDDM amb la sessió LXQt. |
| `validacio-20261211-020037.txt` | Sortida completa de `make validate-equipment`: **totes les comprovacions correctes**. |

| Comprovació | Resultat |
| --- | --- |
| Templates (instantània `base`, sense NAT, informe) | Correcte (2/2) |
| Equips del pla (grup, CPU, RAM, xarxa, MAC, clon enllaçat, etiqueta DMI) | Correcte (20/20) |
| Arrencada dels clons fins a `<nom> login:` (`make deploy_equipment`) | Correcte (19/19) |
| pve01: nom, IP estàtica, passarel·la, Proxmox VE 9.2 (pve-manager 9.2.2), ext4 + LVM-thin, sense ZFS | Correcte |
| pve01: virtualització niada (`svm`, `/dev/kvm`, `kvm_amd`, VM QEMU amb `-accel kvm`) | Correcte |
| pve01: claus del professor i personal a `root` | Correcte |
| pve01: ping a mikrotik0-3 i a 1.1.1.1 | Correcte (5/5) |
| dbsrv: SSH com a `sysadmin` amb la clau personal, nom propi, clau del professor, DHCP, sudo, `machine-id` propi | Correcte |
| Només mikrotik0 amb NAT | Correcte |

## 9. Incidències i solucions

| Incidència | Causa | Solució |
| --- | --- | --- |
| La URL de Debian 13.7.0 de l'enunciat retorna 404. | Publicació de Debian 13.8.0: la 13.7.0 es mou a `cdimage/archive`. | URL de l'arxiu oficial a `configs/versions.conf`, mateixa SHA256. Sense canviar de versió. |
| El primer template no tenia `dbus`: `systemctl` fallava sense root i `systemd-logind` no funcionava (sense apagada ACPI). | El template s'instal·la sense paquets recomanats i `dbus` és un recomanat de systemd. | Afegits `dbus`, `libpam-systemd` i `systemd-timesyncd` a les llistes de paquets. Detectat per l'informe automàtic del template. |
| Al servidor, l'objectiu per defecte era `graphical.target`. | Valor per defecte de systemd a Debian. | `late_command` fixa `multi-user.target` al server i `graphical.target` al desktop. |
| `/etc/hosts` del template tenia el domini `.home`. | El DHCP de la NAT de construcció de VirtualBox envia el seu domini, que té prioritat sobre el del preseed. | `late_command` fixa `danivelascofp23.lan`; `vcorp-seal` buida `resolv.conf`. |
| L'instal·lador Debian instal·la sempre `popularity-contest`. | Comportament de `pkgsel`. | `late_command` el purga; l'informe ho comprova. |
| La primera validació de pve01 donava errors a totes les dades remotes tot i que SSH funcionava. | La prova de KVM (`qemu-system-x86_64` dins de l'script enviat amb `ssh ... bash -s`) llegia l'entrada estàndard i es menjava la resta de l'script. | `qemu ... </dev/null`. |
| El validador no trobava el mode promiscu de la NIC de pve01. | `VBoxManage showvminfo --machinereadable` no mostra la *Promisc Policy*. | Es llegeix de la sortida normal (`NIC 1: ... Promisc Policy: allow-all`). |
| L'SSH al clon (via IPv6 d'enllaç local) fallava amb `percent_expand: unknown key %v`. | A `ssh_config`, `%` és un caràcter d'expansió i l'adreça era `fe80::…%vmbr0`. | S'escriu `%%vmbr0`. |
| Durant la validació els clons van passar de 15 s a uns 100 s d'arrencada, i dbsrv no es va apagar amb ACPI ni responia a SSH a temps. | L'amfitrió (portàtil) va quedar amb la CPU limitada, unes 6 vegades més lenta. Amb l'arrencada tan lenta, la pulsació ACPI arribava abans que `systemd-logind` l'escoltés. No és un problema del laboratori. | La validació espera `<nom> login:` a la consola sèrie abans de l'SSH i el reintenta; `vm_shutdown` repeteix la pulsació ACPI cada 10 s. |
| Amb `~/.ssh/config`, `ssh vcorp-pve01` entrava com a `sysadmin`. | A OpenSSH mana el primer valor trobat i el bloc genèric `Host vcorp-*` anava abans. | Al README, el bloc de pve01 va davant del genèric. |
| La comprovació de NAT fallava per una VM antiga de proves (`tpl-debian-server`, del 16/11, sense instal·lar i amb NAT) al grup `/VirtualCorp/templates`. | Restes d'una prova anterior a aquesta activitat. | S'ha esborrat (VM, disc i ISO) amb el vistiplau del responsable. |
| `proxmox-auto-install-assistant` no està disponible a l'amfitrió (Ubuntu). | Només es distribueix al repositori APT de Proxmox. | Per no afegir un repositori extern a l'amfitrió ni executar-hi un binari descarregat a part, s'afegeixen els mateixos fitxers amb `xorriso`, seguint el codi font oficial de l'eina. |
