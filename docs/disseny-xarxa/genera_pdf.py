#!/usr/bin/env python3
"""Genera el PDF del disseny lògic i físic de la xarxa de la delegació 28.

Llegeix l'inventari d'equips de configs/address-plan.tsv (la mateixa font que
fan servir els scripts de desplegament), escriu l'HTML amb els diagrames SVG a
docs/disseny-xarxa/disseny-xarxa-delegacio28.html i el converteix a PDF amb
Chrome/Chromium en mode headless:

    python3 docs/disseny-xarxa/genera_pdf.py

Només fa servir la biblioteca estàndard de Python.
"""

import csv
import html
import shutil
import subprocess
import sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLAN = ROOT / "configs" / "address-plan.tsv"
OUT_DIR = ROOT / "docs" / "disseny-xarxa"
HTML_OUT = OUT_DIR / "disseny-xarxa-delegacio28.html"
PDF_OUT = ROOT / "docs" / "disseny-xarxa-delegacio28.pdf"

D = 28
DOMAIN = "danivelascofp23"

SEGMENTS = [
    # intnet, subxarxa, passarel·la, router/interfície, ús, adreces fixes/reservades, pool previst
    ("dmz", f"10.{D}.0.192/27", f"10.{D}.0.193", "mikrotik0 · ether3", "DMZ: serveis publicats a Internet",
     f"websrv .197", f"10.{D}.0.210 – .220"),
    ("privada", f"10.{D}.0.128/26", f"10.{D}.0.129", "mikrotik0 · ether4", "Zona privada del CPD",
     "pve01 .133 (estàtica), dbsrv .134, infosrv .135, dhcp01 .136*, dns01 .137*", f"10.{D}.0.160 – .190"),
    ("pl0", f"10.{D}.0.0/25", f"10.{D}.0.1", "mikrotik1 · ether4", "Planta baixa: consergeria i expositors",
     "conserge1-2 .10-.11, expo1-4 .33-.36, printer0 .65", f"10.{D}.0.100 – .126"),
    ("pl1", f"10.{D}.1.0/24", f"10.{D}.1.1", "mikrotik2 · ether4", "Planta 1: desenvolupament",
     "servidors de projecte .10-.13*, printer1 .65", f"10.{D}.1.100 – .254"),
    ("pl2", f"10.{D}.2.0/24", f"10.{D}.2.1", "mikrotik2 · ether5", "Planta 2: desenvolupament",
     "servidors de projecte .10-.11*, printer2 .65", f"10.{D}.2.100 – .254"),
    ("pl3", f"10.{D}.3.0/25", f"10.{D}.3.1", "mikrotik3 · ether3", "Planta 3: departaments corporatius",
     "printer3 .65", f"10.{D}.3.10 – .50"),
    ("pl3_direccio", f"10.{D}.3.128/25", f"10.{D}.3.129", "mikrotik3 · ether4", "Planta 3: xarxa aïllada de direcció",
     "director1-3 .130-.132", f"10.{D}.3.140 – .150"),
]

LINKS = [
    ("rt0_1", f"10.{D}.0.224/30", "mikrotik0 · ether2 (.225)", "mikrotik1 · ether2 (.226)"),
    ("rt1_2", f"10.{D}.0.228/30", "mikrotik1 · ether3 (.229)", "mikrotik2 · ether2 (.230)"),
    ("rt2_3", f"10.{D}.0.232/30", "mikrotik2 · ether3 (.233)", "mikrotik3 · ether2 (.234)"),
]

CHANGES = [
    ("Routers", "4 Cisco 2911 físics (Router0-3)",
     "4 MikroTik CHR (RouterOS 7.21.4) a VirtualBox: mikrotik0-3 = router0-3",
     "Laboratori virtualitzat i automatitzat (activitat 1)."),
    ("Plantes per router", "Router0 = planta baixa, Router1-3 = plantes 1-3",
     "mikrotik0: CPD (dmz, privada) i sortida a Internet; mikrotik1: pl0; mikrotik2: pl1 i pl2; mikrotik3: pl3 i pl3_direccio",
     "Topologia de referència de VirtualCorp (relays DHCP i rutes de les activitats següents)."),
    ("Switches", "7 Cisco Catalyst 2960 i 3 punts d'accés",
     "Un switch virtual per segment: xarxes internes de VirtualBox amb els noms de l'enunciat",
     "Cada xarxa interna és un domini de difusió aïllat."),
    ("Servidors del CPD", "intrasrv, filesrv, datasrv (privada); websrv, coresrv, streamingsrv (DMZ)",
     "pve01 (.133), dbsrv (.134), infosrv (.135) a privada; websrv (.197) a la DMZ",
     "Adreces i noms fixats per l'enunciat general. Intranet, directori, streaming, etc. aniran en contenidors a Proxmox."),
    ("Virtualització", "Servidors físics dedicats",
     "pve01 amb Proxmox VE 9.2 (virtualització niada) per als serveis en contenidors",
     "Millor aprofitament de recursos, còpies i creixement (enunciat, apartat 4)."),
    ("Taller de sistemes", "10.0.2.0/24 amb PC sistemes 1-4",
     "Eliminat",
     "10.0.0.0/16 queda reservada per a la NAT de VirtualBox; no forma part de cap delegació."),
    ("Direcció", "director1 i director2", "director1, director2 i director3",
     "L'equip directiu de la delegació té tres persones."),
    ("Configuració IP dels equips", "Adreces estàtiques per equip",
     "Tots els equips per DHCP (reserves per MAC); només pve01 és estàtic",
     "Requisit de l'activitat 2. Les MAC són fixes i es documenten al pla d'adreçament."),
    ("Encaminament", "RIPv2", "RIP a RouterOS (es manté) + NAT (masquerade) a mikrotik0", "Sense canvis de disseny."),
]

COLORS = {
    "proxmox": ("#ede7f6", "#5e35b1"),
    "server": ("#e3f2fd", "#1565c0"),
    "printer": ("#fff3e0", "#e65100"),
    "desktop": ("#e8f5e9", "#2e7d32"),
    "router": ("#eceff1", "#37474f"),
    "switch": ("#fafafa", "#607d8b"),
}


def load_plan():
    lines = [l for l in PLAN.read_text(encoding="utf-8").splitlines() if l and not l.startswith("#")]
    return list(csv.DictReader(lines, delimiter="\t"))


def kind_of(row):
    if row["source"] == "proxmox":
        return "proxmox"
    if row["hostname"].startswith("printer"):
        return "printer"
    return row["source"]


def esc(s):
    return html.escape(str(s))


def box(x, y, w, h, kind, title, sub=None, rx=6, bold=True):
    fill, stroke = COLORS[kind]
    out = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}" stroke-width="1.4"/>']
    ty = y + (h / 2 + 4 if not sub else h / 2 - 2)
    weight = "600" if bold else "400"
    out.append(f'<text x="{x + w / 2}" y="{ty}" text-anchor="middle" font-size="11" font-weight="{weight}" fill="#212121">{esc(title)}</text>')
    if sub:
        out.append(f'<text x="{x + w / 2}" y="{ty + 12}" text-anchor="middle" font-size="9" fill="#455a64">{esc(sub)}</text>')
    return "\n".join(out)


def line(x1, y1, x2, y2, color="#78909c", width=1.4, dash=None):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="{width}"{d}/>'


def text(x, y, s, size=10, anchor="middle", color="#37474f", weight="400"):
    return f'<text x="{x}" y="{y}" text-anchor="{anchor}" font-size="{size}" font-weight="{weight}" fill="{color}">{esc(s)}</text>'


# Posicions comunes dels dos diagrames
ROUTER_X = {"mikrotik0": 150, "mikrotik1": 430, "mikrotik2": 690, "mikrotik3": 950}
SEG_X = {"dmz": 85, "privada": 215, "pl0": 430, "pl1": 625, "pl2": 755, "pl3": 885, "pl3_direccio": 1015}
SEG_ROUTER = {"dmz": "mikrotik0", "privada": "mikrotik0", "pl0": "mikrotik1", "pl1": "mikrotik2",
              "pl2": "mikrotik2", "pl3": "mikrotik3", "pl3_direccio": "mikrotik3"}
W = 1100


def physical_svg(plan):
    rows_by_net = {}
    for r in plan:
        rows_by_net.setdefault(r["network"], []).append(r)
    max_hosts = max(len(v) for v in rows_by_net.values())
    h = 360 + max_hosts * 27 + 20
    s = [f'<svg viewBox="0 0 {W} {h}" xmlns="http://www.w3.org/2000/svg" font-family="DejaVu Sans, Arial, sans-serif">']
    # Internet i NAT de VirtualBox
    s.append('<ellipse cx="150" cy="42" rx="70" ry="24" fill="#fff" stroke="#90a4ae" stroke-width="1.4"/>')
    s.append(text(150, 40, "Internet", 11, weight="600"))
    s.append(text(150, 53, "(NAT de VirtualBox)", 9))
    s.append(line(150, 66, 150, 140, "#c62828", 2))
    s.append(text(160, 105, "ether1 · NAT (DHCP)", 9, "start", "#c62828"))
    # Routers i enllaços
    names = list(ROUTER_X)
    for i, (a, b) in enumerate(zip(names, names[1:])):
        x1, x2 = ROUTER_X[a] + 55, ROUTER_X[b] - 55
        s.append(line(x1, 165, x2, 165, "#37474f", 2))
        s.append(text((x1 + x2) / 2, 158, LINKS[i][0], 10, weight="600"))
        s.append(text((x1 + x2) / 2, 180, LINKS[i][1], 9))
    for i, r in enumerate(names):
        s.append(box(ROUTER_X[r] - 55, 140, 110, 50, "router", r, f"router{i} · RouterOS"))
    # Switches (xarxes internes)
    for net, x in SEG_X.items():
        rx = ROUTER_X[SEG_ROUTER[net]]
        s.append(line(rx, 190, x, 250))
        s.append(box(x - 55, 250, 110, 34, "switch", net, "xarxa interna"))
        hosts = rows_by_net.get(net, [])
        if hosts:
            s.append(line(x, 284, x, 300 + (len(hosts) - 1) * 27 + 11))
        for j, r in enumerate(hosts):
            y = 300 + j * 27
            k = kind_of(r)
            s.append(box(x - 52, y, 104, 22, k, r["hostname"], bold=False, rx=4))
    # Llegenda
    ly = h - 18
    lx = 20
    for k, label in [("router", "Router MikroTik"), ("switch", "Xarxa interna VirtualBox"), ("proxmox", "Proxmox VE (ISO)"),
                     ("server", "Clon template server"), ("printer", "Impressora (clon server)"), ("desktop", "Clon template desktop")]:
        fill, stroke = COLORS[k]
        s.append(f'<rect x="{lx}" y="{ly - 10}" width="14" height="12" rx="2" fill="{fill}" stroke="{stroke}"/>')
        s.append(text(lx + 19, ly, label, 9, "start"))
        lx += 175
    s.append("</svg>")
    return "\n".join(s)


def logical_svg():
    h = 470
    s = [f'<svg viewBox="0 0 {W} {h}" xmlns="http://www.w3.org/2000/svg" font-family="DejaVu Sans, Arial, sans-serif">']
    s.append('<ellipse cx="150" cy="40" rx="78" ry="24" fill="#fff" stroke="#90a4ae" stroke-width="1.4"/>')
    s.append(text(150, 37, "Internet", 11, weight="600"))
    s.append(text(150, 50, "10.0.2.0/24 (NAT VirtualBox)", 8))
    s.append(line(150, 64, 150, 130, "#c62828", 2))
    s.append(text(160, 95, "10.0.2.15 (DHCP) · masquerade", 9, "start", "#c62828"))
    s.append(text(160, 107, "ruta per defecte → 10.0.2.2", 9, "start", "#c62828"))
    names = list(ROUTER_X)
    ips = {"mikrotik0": [".225"], "mikrotik1": [".226", ".229"], "mikrotik2": [".230", ".233"], "mikrotik3": [".234"]}
    for i, (a, b) in enumerate(zip(names, names[1:])):
        x1, x2 = ROUTER_X[a] + 60, ROUTER_X[b] - 60
        s.append(line(x1, 160, x2, 160, "#37474f", 2))
        s.append(text((x1 + x2) / 2, 152, LINKS[i][1], 10, weight="600"))
        left = LINKS[i][2].split("(")[1].rstrip(")")
        right = LINKS[i][3].split("(")[1].rstrip(")")
        s.append(text(x1 + 4, 175, left, 9, "start"))
        s.append(text(x2 - 4, 175, right, 9, "end"))
    gw_default = {"mikrotik0": "per defecte: NAT", "mikrotik1": "per defecte → .225",
                  "mikrotik2": "per defecte → .229", "mikrotik3": "per defecte → .233"}
    for r in names:
        s.append(box(ROUTER_X[r] - 60, 130, 120, 58, "router", r, "RIP · " + gw_default[r]))
    for seg in SEGMENTS:
        net, cidr, gw, rif, use, _, _ = seg
        x = SEG_X[net]
        rx = ROUTER_X[SEG_ROUTER[net]]
        s.append(line(rx, 188, x, 250))
        s.append(text((rx + x) / 2 + (8 if x >= rx else -8), 225, "." + gw.split(".")[-1],
                      9, "start" if x >= rx else "end", "#1565c0", "600"))
        fill, stroke = COLORS["switch"]
        s.append(f'<rect x="{x - 60}" y="250" width="120" height="74" rx="8" fill="{fill}" stroke="{stroke}" stroke-width="1.4"/>')
        s.append(text(x, 268, net, 11, weight="600", color="#212121"))
        s.append(text(x, 284, cidr, 10, color="#1565c0", weight="600"))
        s.append(text(x, 298, "gw " + gw, 9))
        mask = {"/24": "255.255.255.0", "/25": "255.255.255.128", "/26": "255.255.255.192", "/27": "255.255.255.224"}[cidr[-3:]]
        s.append(text(x, 312, mask, 8, color="#607d8b"))
    # Notes de cada segment
    notes = {
        "dmz": ["websrv .197"],
        "privada": ["pve01 .133 (fixa)", "dbsrv .134", "infosrv .135"],
        "pl0": ["conserge .10-.11", "expo1-4 .33-.36", "printer0 .65"],
        "pl1": ["printer1 .65", "pool .100-.254"],
        "pl2": ["printer2 .65", "pool .100-.254"],
        "pl3": ["printer3 .65", "pool .10-.50"],
        "pl3_direccio": ["director1-3", ".130-.132"],
    }
    for net, x in SEG_X.items():
        for j, n in enumerate(notes[net]):
            s.append(text(x, 345 + j * 13, n, 9))
    s.append(text(20, h - 40, "Encaminament dinàmic RIP entre els quatre routers; mikrotik0 és l'única sortida a Internet (NAT de VirtualBox + masquerade).", 10, "start"))
    s.append(text(20, h - 24, "Tots els equips obtenen la IP per DHCP (reserva per MAC). pve01 té IP estàtica perquè ha d'arrencar abans que el servei DHCP.", 10, "start"))
    s.append("</svg>")
    return "\n".join(s)


def table(headers, rows, cls=""):
    out = [f'<table class="{cls}"><thead><tr>' + "".join(f"<th>{esc(h)}</th>" for h in headers) + "</tr></thead><tbody>"]
    for r in rows:
        out.append("<tr>" + "".join(f"<td>{esc(c)}</td>" for c in r) + "</tr>")
    out.append("</tbody></table>")
    return "\n".join(out)


def build_html(plan):
    template_name = {"server": "tpl-debian13-server", "desktop": "tpl-debian13-desktop", "proxmox": "ISO Proxmox VE 9.2-1"}
    inv_rows = [(r["hostname"], r["role"], template_name[r["source"]], r["network"], r["ipv4"], r["mac"],
                 r["cpus"], r["memory_mb"]) for r in plan]
    counts = {}
    for r in plan:
        counts[kind_of(r)] = counts.get(kind_of(r), 0) + 1
    today = date.today().strftime("%d/%m/%Y")
    css = """
    @page { size: A4 landscape; margin: 14mm 12mm; }
    body { font-family: 'DejaVu Sans', Arial, sans-serif; font-size: 9.5pt; color: #212121; }
    h1 { font-size: 20pt; margin: 0 0 4px; color: #0d47a1; }
    h2 { font-size: 13pt; color: #0d47a1; border-bottom: 2px solid #0d47a1; padding-bottom: 3px; margin-top: 18px; }
    .sub { color: #455a64; font-size: 10.5pt; margin: 2px 0; }
    table { border-collapse: collapse; width: 100%; margin: 8px 0; }
    th { background: #0d47a1; color: #fff; text-align: left; padding: 4px 6px; font-size: 8.5pt; }
    td { border-bottom: 1px solid #cfd8dc; padding: 3px 6px; font-size: 8.5pt; vertical-align: top; }
    tr:nth-child(even) td { background: #f5f7f9; }
    .page { page-break-before: always; }
    .note { color: #455a64; font-size: 8.5pt; }
    svg { width: 100%; height: auto; }
    .cover { border-left: 6px solid #0d47a1; padding-left: 14px; margin-bottom: 10px; }
    """
    seg_rows = [(s[0], s[1], s[2], s[3], s[4], s[5], s[6]) for s in SEGMENTS]
    parts = [f"""<!DOCTYPE html><html lang="ca"><head><meta charset="utf-8">
<title>Disseny de xarxa · VirtualCorp delegació {D}</title><style>{css}</style></head><body>
<div class="cover">
<h1>VirtualCorp · Delegació {D} ({DOMAIN})</h1>
<p class="sub"><b>Disseny lògic i físic de la xarxa</b> · revisió 2 (activitat 2: templates i desplegament de la infraestructura)</p>
<p class="sub">Rang assignat: <b>10.{D}.0.0/16</b> · Dominis: <b>{DOMAIN}.lan</b> (intern), <b>{DOMAIN}.com</b> (DMZ) · Data: {today}</p>
<p class="sub">Disseny original: Dani Velasco i Diego Laurin (octubre 2026) · Revisió: Dani Velasco</p>
</div>
<p>Aquest document actualitza el projecte de xarxa de la delegació 28 elaborat al mòdul de Serveis de xarxa i Internet
per reflectir la infraestructura que es desplega a VirtualBox: quatre routers MikroTik, {len(SEGMENTS)} segments de xarxa
interna, {counts.get('server', 0)} servidors i {counts.get('printer', 0)} servidors d'impressió (template Debian Server),
{counts.get('desktop', 0)} equips d'usuari (template Debian Desktop) i el node Proxmox VE pve01.
La font de l'inventari és <code>configs/address-plan.tsv</code>, la mateixa que fan servir els scripts de desplegament.</p>

<h2>1. Canvis respecte del disseny original</h2>
{table(["Element", "Disseny original (v1)", "Disseny actual (v2)", "Motiu"], CHANGES)}
<p class="note">* Adreces reservades per a serveis d'activitats posteriors (dhcp01, dns01, servidors de projecte).</p>

<h2 class="page">2. Segments de xarxa i adreçament</h2>
{table(["Xarxa interna", "Subxarxa", "Passarel·la", "Router · interfície", "Ús", "Adreces fixes / reservades", "Pool DHCP previst"], seg_rows)}
<h2>3. Enllaços entre routers i encaminament</h2>
{table(["Xarxa interna", "Subxarxa", "Extrem A", "Extrem B"], LINKS)}
<p>Els routers intercanvien les rutes amb <b>RIP</b>; mikrotik1-3 tenen, a més, una ruta per defecte cap al router anterior.
mikrotik0 rep la seva ruta per defecte pel DHCP de la NAT de VirtualBox i fa <i>masquerade</i> de tot el trànsit que surt per ether1.
És l'única màquina amb una interfície NAT: la resta d'equips es connecten exclusivament a xarxes internes.</p>

<h2 class="page">4. Topologia física (VirtualBox)</h2>
<p class="note">Cada xarxa interna de VirtualBox fa de switch del seu segment. Totes les interfícies dels equips són de tipus
<i>Internal Network</i> amb el nom exacte del segment.</p>
{physical_svg(plan)}

<h2 class="page">5. Topologia lògica</h2>
{logical_svg()}

<h2 class="page">6. Inventari d'equips</h2>
{table(["Equip", "Rol", "Origen", "Xarxa", "IPv4 prevista", "MAC (NIC 1)", "vCPU", "RAM (MB)"], inv_rows)}
<p class="note">Les MAC són fixes: 08:00:27 (VirtualBox) : 1c (delegació 28) : segment (00-04 plantes, 0a privada, 0b dmz) : darrer octet de la IP
en hexadecimal (f1 per als equips del pool dinàmic). Així les reserves DHCP de l'activitat següent no depenen de MAC aleatòries.</p>

<h2>7. Plataforma de virtualització</h2>
{table(["Element", "Configuració"], [
        ("Template Debian Server", "Debian 13 (ISO 13.7.0 netinst), sense entorn gràfic: openssh-server, sudo, python3. Disc 20 GB. Base de servidors i impressores."),
        ("Template Debian Desktop", "Debian 13 amb LXQt (lxqt-core), SDDM i Falkon; sense Firefox ni ofimàtica. Disc 25 GB. Base dels equips d'usuari."),
        ("Clons enllaçats", "Cada equip Debian és un clon enllaçat de la instantània «base» del seu template: comparteix el disc base i només desa els canvis propis."),
        ("Accés administratiu", "Usuari sysadmin amb les claus SSH del professor (vcorp_auditor) i de l'alumne; sudo sense contrasenya; SSH només amb clau."),
        ("pve01", "Proxmox VE 9.2-1 instal·lat de manera desatesa des de la ISO. 4 vCPU, 8 GB de RAM, disc de 64 GB, ext4 sobre LVM (local-lvm amb LVM-thin), virtualització niada activada. IP estàtica 10.28.0.133/26, passarel·la 10.28.0.129, bridge vmbr0 sobre la xarxa privada (NIC en mode promiscu per als contenidors)."),
    ])}
</body></html>"""]
    return "\n".join(parts)


def find_chrome():
    for name in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser"):
        path = shutil.which(name)
        if path:
            return path
    return None


def main():
    plan = load_plan()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    HTML_OUT.write_text(build_html(plan), encoding="utf-8")
    print(f"HTML: {HTML_OUT.relative_to(ROOT)}")
    chrome = find_chrome()
    if not chrome:
        print("No s'ha trobat Chrome/Chromium: només s'ha generat l'HTML.", file=sys.stderr)
        return 1
    subprocess.run([chrome, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
                    f"--print-to-pdf={PDF_OUT}", HTML_OUT.as_uri()],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print(f"PDF:  {PDF_OUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
