# Activitat 3 · Automatització amb Ansible i VPN WireGuard (delegació 28)

Delegació: **28** · Rang: **10.28.0.0/16** · Node de control: l'ordinador de
l'alumne (Ansible 2.20, `community.routeros` 3.14, `ansible.netcommon` 8.2,
wireguard-tools 1.0)

Tot el codi és a `automation/ansible/`, i les ordres s'executen des d'aquest
directori (o amb els targets del Makefile):

```bash
cd automation/ansible
ansible-inventory --list
ansible-playbook playbooks/start_routers.yml        # make start-routers
ansible-playbook playbooks/stop_routers.yml         # make stop-routers
ansible-playbook playbooks/configure_wireguard.yml  # make configure-wireguard
```

Prova del client (des de l'arrel del repositori; necessita `sudo` per a `wg-quick`):

```bash
sudo automation/ansible/tests/test_vpn_client.sh
```

## 1. Estructura

```text
automation/ansible/
├── ansible.cfg
├── inventories/
│   ├── lab.yml                          # localhost (VBoxManage) + mikrotik0 (network_cli)
│   └── group_vars/all/wireguard.yml     # variables de la VPN (no secretes)
├── playbooks/
│   ├── start_routers.yml
│   ├── stop_routers.yml
│   └── configure_wireguard.yml
├── roles/
│   ├── start_vm/                        # inicia una VM si no està en marxa
│   ├── stop_vm/                         # aturada ACPI i espera de poweroff
│   ├── vbox_nat_forward/                # regla de reenviament de la NAT de VirtualBox
│   ├── wireguard_client/                # claus i fitxer del client (node de control)
│   └── wireguard_server/                # interfície, peers i tallafoc a mikrotik0
└── tests/
    └── test_vpn_client.sh               # prova completa del client (amb sudo)
```

## 2. Primera part: iniciar i aturar els routers

`inventories/lab.yml` defineix `localhost` (connexió local, `vboxmanage_bin` i la
llista `mikrotik_routers`). Els rols `start_vm` i `stop_vm` consulten primer l'estat
amb `VBoxManage showvminfo --machinereadable` i només actuen si cal:

- `start_vm`: `startvm --type headless` només si la VM no és `running`.
- `stop_vm`: `controlvm acpipowerbutton` només si és `running`, i espera (30 × 2 s)
  que l'estat sigui `poweroff`. No hi ha aturada forçada.

Els playbooks recorren `mikrotik_routers` amb `include_role` i `loop_var: router_vm`.
Per actuar només sobre un router: `-e '{"mikrotik_routers": ["mikrotik0"]}'`.

Prova (`docs/evidencies/activitat-03/routers-start-stop.txt`):

| Execució | Resultat | Routers en marxa després |
| --- | --- | --- |
| `stop_routers.yml` (1a) | `changed=4` | cap |
| `stop_routers.yml` (2a) | `changed=0` (8 tasques omeses) | cap |
| `start_routers.yml` (1a) | `changed=4` | els 4 |
| `start_routers.yml` (2a) | `changed=0` (4 tasques omeses) | els 4 |

## 3. Segona part: VPN WireGuard

### 3.1. Adreçament i variables

Totes les variables són a `inventories/group_vars/all/wireguard.yml`, separades de
les tasques:

| Variable | Valor | Descripció |
| --- | --- | --- |
| `wg_network` | `10.28.10.0/24` | Rang del túnel. No coincideix amb cap xarxa de la delegació (10.28.0.0/25 … 10.28.3.128/25), ni amb la NAT de VirtualBox (10.0.2.0/24), ni amb la xarxa del client (192.168.x.0/24 a casa). |
| `wg_server_address` | `10.28.10.1/24` | mikrotik0 al túnel. |
| `wg_clients` | `admin01` → `10.28.10.2/32` | Una adreça diferent per client. |
| `wg_interface` / `wg_listen_port` | `wg-vcorp` / UDP `51820` | Interfície i port d'escolta a mikrotik0. |
| `wg_allowed_networks` | `10.28.0.128/26`, `10.28.0.192/27`, `10.28.0.224/28` | Segments autoritzats: privada (pve01, dbsrv, infosrv), DMZ (websrv) i enllaços entre routers (gestió de mikrotik1-3). |
| `wg_forward_host_ip:port` | `127.0.0.1:51820` | Reenviament UDP de VirtualBox (node de control → mikrotik0). |
| `wg_endpoint` | `127.0.0.1:51820` | Endpoint del client (laboratori local; cap adreça pública). |

**AllowedIPs del client (túnel dividit):** `10.28.10.0/24, 10.28.0.128/26,
10.28.0.192/27, 10.28.0.224/28`. No s'hi inclouen les plantes (pl0-pl3) ni direcció
(pl3_direccio): són xarxes d'usuaris, no d'administració. El trànsit d'Internet del
client no passa per la VPN.

### 3.2. Claus

- **Servidor:** RouterOS genera la clau privada en crear la interfície; no surt mai
  del router. Ansible només en llegeix la clau pública.
- **Client:** `wg genkey` i `wg pubkey` al node de control, a `artifacts/vpn/`
  (directori 0700, ignorat per Git). La clau privada (`admin01.key`) i el fitxer del
  client (`vcorp-admin01.conf`) tenen permisos 0600. Les tasques que les llegeixen o
  escriuen tenen `no_log: true` (al registre surten com a `censored`).
- La clau pública del servidor no canvia en tornar a executar el playbook ni en
  reiniciar el router (la interfície es corregeix amb `set`, mai no es torna a crear).

### 3.3. Playbook `configure_wireguard.yml`

Tres *plays*, en aquest ordre:

1. **localhost**: `wireguard_client` (`keys.yml`) genera o llegeix les claus dels
   clients; `vbox_nat_forward` crea el reenviament UDP de VirtualBox.
2. **mikrotik0** (`network_cli`, `community.routeros.command`): `wireguard_server`.
3. **localhost**: `wireguard_client` (`config.yml`) escriu el fitxer del client amb la
   clau pública del servidor.

Connexió a RouterOS: `ansible_host: 127.0.0.1`, `ansible_port: 2200`, usuari
`sysadmin+cet1024w` i clau `~/.ssh/vcorp_sysadmin` (camí, no la clau). El sufix
`+cet1024w` són opcions de consola de RouterOS (sense colors ni detecció de terminal,
1024 columnes) que recomana la guia SSH de `community.routeros`: sense aquest sufix,
`network_cli` no reconeixia el *prompt* i esgotava el temps d'espera.

**Idempotència a RouterOS.** `community.routeros.command` només envia ordres, així que
el rol fa servir `tasks/ensure_object.yml` per a cada objecte:

1. Compta els objectes que ja coincideixen del tot (`find where <identitat> <valors>`)
   i els que tenen la mateixa identitat (nom o comentari `vcorp-wg: …`).
2. Si no n'hi ha cap amb aquesta identitat, el crea; si n'hi ha un amb valors
   diferents, el corregeix (`set` per a la interfície; esborrar i tornar a crear per
   a la resta); si coincideix, no fa res.

Les regles de tallafoc es col·loquen sempre davant de les que no són d'aquest rol, i
les d'acceptació davant de les de descart.

### 3.4. Configuració de mikrotik0

| Objecte | Configuració |
| --- | --- |
| Interfície | `wg-vcorp`, `listen-port=51820`, `mtu=1420` |
| Adreça | `10.28.10.1/24` a `wg-vcorp` |
| Peer | `admin01`: clau pública del client, `allowed-address=10.28.10.2/32` |
| Llista d'adreces | `vcorp-wg-allowed`: els tres segments autoritzats |

Regles de tallafoc afegides (mikrotik0 no en tenia cap), en aquest ordre:

| # | Cadena | Regla | Acció |
| --- | --- | --- | --- |
| 0 | input | UDP 51820 des d'`ether1` (NAT) | accept |
| 1 | input | ICMP des de `wg-vcorp` | accept |
| 2 | input | TCP 22 des de `wg-vcorp` | accept |
| 3 | forward | des de `wg-vcorp` cap a `vcorp-wg-allowed` | accept |
| 4 | input | la resta des de `wg-vcorp` | drop |
| 5 | forward | la resta des de `wg-vcorp` | drop |

No s'ha afegit cap NAT entre el túnel i les xarxes internes: l'única regla NAT continua
sent el `masquerade` de sortida per `ether1`.

### 3.5. Reenviament UDP de VirtualBox

Regla `wireguard,udp,127.0.0.1,51820,,51820` a la NIC 1 (NAT) de mikrotik0. El rol
`vbox_nat_forward` la consulta abans (`showvminfo`) i només la crea o corregeix si cal,
amb `controlvm natpf1` (VM engegada) o `modifyvm --natpf1` (aturada). Escolta només a
`127.0.0.1`: només el mateix ordinador pot connectar-s'hi. Per a un client d'un altre
equip caldria escoltar a una adreça accessible del node de control, obrir el port al
seu tallafoc i, si escau, al router físic.

### 3.6. Encaminament de retorn (RIP)

mikrotik0 té `redistribute=connected,rip`: en crear `10.28.10.0/24` a `wg-vcorp`, la
xarxa és connectada i RIP l'anuncia sola. No ha calgut cap canvi. Comprovació:

| Router | Ruta cap a 10.28.10.0/24 |
| --- | --- |
| mikrotik1 | `DAr 10.28.10.0/24 10.28.0.225%ether2` (RIP) |
| mikrotik2 | `DAr 10.28.10.0/24 10.28.0.229%ether2` (RIP) |
| mikrotik3 | `DAr 10.28.10.0/24 10.28.0.233%ether2` (RIP) |

pve01 (i la resta d'equips de la privada) tenen mikrotik0 com a passarel·la per defecte.

## 4. Proves

| Prova | Resultat | Evidència |
| --- | --- | --- |
| Playbook de configuració, 1a execució | 12 objectes creats a mikrotik0 + reenviament + claus i fitxer del client | `configure-wireguard.txt` |
| Execucions següents | `changed=0` (sense interfícies, adreces, peers ni regles duplicades) | `configure-wireguard.txt` |
| Reinici de mikrotik0 (`stop_routers`/`start_routers` amb `-e`) | Configuració WireGuard i reenviament de VirtualBox intactes; playbook posterior `changed=0`; mateixa clau pública | `persistencia-mikrotik0.txt` |
| Rutes de retorn | Els tres routers interns aprenen 10.28.10.0/24 per RIP | apartat 3.6 |
| Client: `wg-quick up` i handshake | Handshake als dos extrems: al client `latest handshake: Now`; a RouterOS `last-handshake=0s`, `current-endpoint-address=10.0.2.2` (la NAT de VirtualBox) | `vpn-client-20261211-220338.txt` |
| Túnel dividit | Rutes pel túnel només cap a 10.28.10.0/24 i els tres segments autoritzats; 1.1.1.1 surt per la xarxa local i respon | ídem |
| Segments autoritzats | Ping a 10.28.10.1, mikrotik0 (privada i DMZ), pve01 i mikrotik1-3; SSH directe (sense salt) a pve01 com a root i a mikrotik3 | ídem |
| Segments no autoritzats | pl0 i pl3_direccio no són a AllowedIPs. Amb un client manipulat que els hi afegeix, mikrotik0 els descarta (la regla de descart de *forward* passa de 0 a 4 paquets) i el port 8291 del router queda descartat a *input* | ídem |
| Desactivació i reactivació | Sense túnel, pve01 no és accessible; en reactivar-lo, nou handshake i accés | ídem |
| **Total** | **24 comprovacions correctes, cap error** | ídem |

## 5. Incidències i solucions

| Incidència | Causa | Solució |
| --- | --- | --- |
| `network_cli` esgotava el temps d'espera (`timeout … /system routerboard print`). | La consola de RouterOS envia colors i seqüències de terminal. | Usuari `sysadmin+cet1024w` (guia SSH de `community.routeros`). |
| La 2a execució "corregia" l'adreça i les regles de tallafoc. | A `find where`, RouterOS no compara bé adreces, ports, protocols i interfícies sense cometes (`dst-port=22` → 0 resultats, `dst-port="22"` → 1). | El rol afegeix les cometes als valors de la cerca. Ara la 2a execució dona `changed=0`. |
| El comentari de RouterOS perdia la "ç" d'"enllaços". | El filtre que netejava els comentaris eliminava els caràcters no ASCII. | Es translitera (ç→c, à→a…) en lloc d'eliminar. |
| `wg-quick up` fallava amb `Permission denied` en llegir `artifacts/vpn/vcorp-admin01.conf`, fins i tot com a root. | El perfil AppArmor de `wg-quick` a Ubuntu només li permet llegir `/etc/wireguard/` (`apparmor="DENIED" … profile="wg-quick"`). | S'importa el fitxer a `/etc/wireguard/vcorp-admin01.conf` (root, 0600) i el túnel s'activa pel nom: `sudo wg-quick up vcorp-admin01`. |
| Risc de MTU incorrecta al client. | Amb l'endpoint a 127.0.0.1, `wg-quick` calcula la MTU a partir de `lo` (65536 − 80), però el trànsit acaba passant per la xarxa de VirtualBox (1500). | `MTU = 1420` explícita al fitxer del client (la mateixa que el servidor). |
| La primera versió de la prova amagava l'error de `wg-quick` i continuava amb resultats sense sentit. | Sortida redirigida a `/dev/null`. | La prova desa la sortida de `wg-quick` i s'atura si el túnel no s'activa o no hi ha handshake. |
| La prova del client no es pot fer sense `sudo`. | `wg-quick` necessita root i Ubuntu no permet espais de noms d'usuari sense privilegis (`apparmor_restrict_unprivileged_userns=1`). | Script de prova únic (`tests/test_vpn_client.sh`) que s'executa amb `sudo` i fa les proves com l'usuari. |
