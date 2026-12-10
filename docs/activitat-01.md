# Activitat 1 · Desplegament de la infraestructura de xarxa (delegació 28)

Delegació: **28** · Rang assignat: **10.28.0.0/16** · Responsable: Dani Velasco

## 1. Disseny de xarxa adaptat a la delegació

| Segment | Xarxa interna VirtualBox | Subxarxa | Router · interfície | Adreça del router |
| --- | --- | --- | --- | --- |
| Enllaç router0-router1 | `rt0_1` | 10.28.0.224/30 | mikrotik0 · ether2 / mikrotik1 · ether2 | .225 / .226 |
| Enllaç router1-router2 | `rt1_2` | 10.28.0.228/30 | mikrotik1 · ether3 / mikrotik2 · ether2 | .229 / .230 |
| Enllaç router2-router3 | `rt2_3` | 10.28.0.232/30 | mikrotik2 · ether3 / mikrotik3 · ether2 | .233 / .234 |
| DMZ | `dmz` | 10.28.0.192/27 | mikrotik0 · ether3 | 10.28.0.193 |
| Zona privada (CPD) | `privada` | 10.28.0.128/26 | mikrotik0 · ether4 | 10.28.0.129 |
| Planta baixa general | `pl0` | 10.28.0.0/25 | mikrotik1 · ether4 | 10.28.0.1 |
| Planta 1 | `pl1` | 10.28.1.0/24 | mikrotik2 · ether4 | 10.28.1.1 |
| Planta 2 | `pl2` | 10.28.2.0/24 | mikrotik2 · ether5 | 10.28.2.1 |
| Planta 3 | `pl3` | 10.28.3.0/25 | mikrotik3 · ether3 | 10.28.3.1 |
| Planta 3 · direcció | `pl3_direccio` | 10.28.3.128/25 | mikrotik3 · ether4 | 10.28.3.129 |
| Sortida a Internet | NAT de VirtualBox | DHCP de VirtualBox | mikrotik0 · ether1 | (DHCP) |

S'ha comprovat amb un script que totes les adreces pertanyen a la seva subxarxa,
que no són ni l'adreça de xarxa ni la de difusió i que cap subxarxa se superposa.

## 2. Decisions

- **Encaminament:** RIP (`rip1`) a totes les interfícies amb IP, redistribuint les
  xarxes connectades. mikrotik1, 2 i 3 tenen una ruta per defecte cap al router
  anterior; mikrotik0 rep la seva per DHCP de la NAT de VirtualBox i fa
  `masquerade` cap a `ether1`.
- **Només mikrotik0 té NAT.** La NIC1 dels altres routers només s'usa en mode NAT
  durant el bootstrap per SSH; en acabar, es connecta a la seva primera xarxa interna.
- **Xarxa privada a mikrotik0 (10.28.0.129/26):** necessària perquè pve01
  (10.28.0.133), dbsrv (.134) i infosrv (.135) tinguin passarel·la. Coincideix amb la
  topologia que fan servir les activitats posteriors (mikrotik0 ether4 = privada).
- **Noms de les xarxes internes:** s'utilitzen els noms exactes que exigeix
  l'enunciat (`rt0_1`, `rt1_2`, `rt2_3`, `pl3_direccio`...) per evitar haver de
  redesplegar els routers a l'activitat 2.
- **Accés SSH:** l'usuari `sysadmin` (grup `full`) té autoritzades la clau personal
  `vcorp_sysadmin` i la clau del professor `vcorp_auditor` (sense modificar).
  La contrasenya de `sysadmin` es defineix a `.env` (`ROUTER_SYSADMIN_PASSWORD`) i no
  es versiona.

## 3. Problemes detectats i solucions

| Problema | Solució |
| --- | --- |
| `configs/ssh/vcorp_auditor.pub` s'havia substituït per una clau generada localment (l'script `create_ssh_keys.sh` la regenerava). El professor no hauria tingut accés. | Restaurada la clau original del repositori inicial. L'script ja no genera ni sobreescriu `vcorp_auditor`. |
| La clau del professor no s'instal·lava a cap router (l'intent anterior era a una funció que no s'executa i apuntava a `vcorp-auditor.pub`, que no existeix). | `bootstrap_routeros` importa les dues claus (personal i professor) per a `sysadmin`. |
| Contrasenya de `sysadmin` escrita al codi (repositori públic). | Es llegeix de `ROUTER_SYSADMIN_PASSWORD` a `.env`. Cal canviar-la als routers ja desplegats, perquè l'antiga continua a l'historial de Git. |
| `log_error` no existia (només `log_err`): qualsevol missatge d'error acabava en "command not found". | Afegit l'àlies a `common.sh`; els errors van a stderr. |
| mikrotik0 no tenia interfície a la xarxa privada. | Afegida `privada` 10.28.0.129/26 a ether4. |
| El README mostrava adreces de la delegació 1 (10.1.x.x). | Actualitzat a 10.28.x.x. |

## 4. Validació

`make validate-routers` comprova i desa a `docs/evidencies/activitat-01/`:

- Els quatre routers existeixen i estan en execució.
- Cada NIC està en el mode i la xarxa interna previstos; només mikrotik0 té NAT.
- Accés SSH amb la clau personal a mikrotik0 (127.0.0.1:2200).
- Les claus `vcorp_sysadmin` i `vcorp_auditor` estan autoritzades a `sysadmin`.
- Ping des de mikrotik0 a les adreces dels altres routers, a 1.1.1.1 i a un domini.
- Taula de rutes (rutes RIP).

Comprovacions manuals pendents (des de la consola de VirtualBox de mikrotik1, 2 i 3):

```text
ping 10.28.0.225 count=4
ping 10.28.0.226 count=4
ping 10.28.0.230 count=4
ping 10.28.0.234 count=4
ping 1.1.1.1 count=4
```

Persistència: reiniciar els routers (`/system reboot`) i tornar a executar
`make validate-routers`.

> Les evidències d'aquesta carpeta són sortides reals de l'execució a l'equip
> amfitrió. Encara no se n'ha generat cap amb la versió corregida.
