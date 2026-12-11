# Project components

This page describes the repository's current folders and the files used by the
active router deployment workflow. The lab uses MikroTik RouterOS CHR virtual
machines in VirtualBox.

## Folder structure

```text
.
├── artifacts/
│   └── images/
│       └── chr/
├── automation/
│   ├── ansible/
│   └── scripts/
│       └── bootstrap/
├── configs/
│   └── ssh/
├── docs/
└── infrastructure/
    ├── bash/
    └── terraform/
```

| Folder | Purpose |
| --- | --- |
| `artifacts/images/chr/` | Holds the downloaded RouterOS CHR disk image and other local generated image files. Generated files are ignored by Git; `.gitkeep` preserves the directory when outputs are absent. |
| `artifacts/images/iso/` | Downloaded Debian and Proxmox VE ISOs (pinned in `configs/versions.conf`). Ignored by Git. |
| `artifacts/build/` | Temporary build files (unattended ISOs, rendered preseed and `answer.toml`, logs). Ignored by Git; files with password hashes are deleted after each build. |
| `automation/ansible/` | Ansible automation (activity 3): inventory, roles and playbooks to start/stop the routers and configure the WireGuard VPN on `mikrotik0`. |
| `automation/scripts/bootstrap/` | Bootstrap scripts for initial configuration of the virtual environment (before Ansible can be applied). |
| `configs/ssh/` | Public SSH keys used by the bootstrap scripts and router accounts. Private keys are stored locally, usually in `~/.ssh`. |
| `configs/debian/` | Debian preseed template, package lists and the files copied into the templates (activity 2). |
| `configs/proxmox/` | Proxmox VE automated-installation answer file template (activity 2). |
| `docs/` | Project documentation and the assignment statement. |
| `infrastructure/bash/` | Bash scripts that create VirtualBox routers, connect their network interfaces, and bootstrap RouterOS. |
| `infrastructure/terraform/` | Reserved for Terraform configuration. It currently contains only `.gitkeep`, with no Terraform configuration files. |

## Main files

### Repository root

| File | Functionality |
| --- | --- |
| `Makefile` | Provides the help, router deployment, deletion, reset, and SSH-key targets used by the setup workflow. It loads local settings from `.env`. |
| `.env.example` | Example Make configuration for project paths, SSH key locations, RouterOS image settings, and VirtualBox groups. Copy it to `.env` and adjust it for the local machine. |
| `.gitignore` | Excludes local settings, private credentials, generated images, VirtualBox data, and temporary files from Git. |
| `readme.md` | Project overview, prerequisites, setup steps, and a basic router connectivity check. |

### `automation/scripts/bootstrap/`

| File | Functionality |
| --- | --- |
| `create_ssh_keys.sh` | Generates the personal sysadmin and MikroTik-compatible SSH key pairs. Private keys stay in the local SSH directory; public keys are copied to `configs/ssh/`. It never generates or overwrites the teacher's `vcorp_auditor.pub`. |
| `create_mikrotik_box.sh` | Legacy template-packaging helper. It downloads a CHR image if needed, configures a temporary RouterOS VM, and packages it. The active router deployment workflow does not use this helper. |

### `automation/ansible/`

| File | Functionality |
| --- | --- |
| `ansible.cfg` | Inventory and roles path; host key checking on (new hosts are added on first use). |
| `inventories/lab.yml` | `localhost` (VBoxManage, list of routers) and `mikrotik0` (`network_cli`, RouterOS) without secrets. |
| `inventories/group_vars/all/wireguard.yml` | Non-secret VPN variables: tunnel network, addresses, port, authorized networks, endpoint. |
| `playbooks/start_routers.yml`, `stop_routers.yml` | Start or stop (ACPI) the four routers with the `start_vm` / `stop_vm` roles. |
| `playbooks/configure_wireguard.yml` | Client keys, VirtualBox UDP forward, WireGuard server on `mikrotik0` and client file, in that order. |
| `roles/start_vm`, `roles/stop_vm` | Idempotent start and ACPI shutdown of one VM. |
| `roles/vbox_nat_forward` | Idempotent port-forwarding rule on a VirtualBox NAT NIC. |
| `roles/wireguard_client` | Client key pair (`wg genkey`/`wg pubkey`) and client configuration in `artifacts/vpn/` (ignored by Git). |
| `roles/wireguard_server` | WireGuard interface, address, peers, authorized address list and firewall rules on RouterOS, each checked before it is created. |
| `tests/test_vpn_client.sh` | Brings the client tunnel up (with sudo), tests handshake, authorized and blocked networks, split tunnel and reactivation, and saves evidence. |

### `infrastructure/terraform/`

It currently contains only a `.gitkeep` placeholder. No Terraform configuration files are present yet.

### `configs/ssh/`

| File | Functionality |
| --- | --- |
| `vcorp_auditor.pub` | Teacher's public key (from the starter repository). Authorized for `sysadmin` on every router; do not replace it. |
| `vcorp_mikrotik.pub` | Public key using the MikroTik-compatible key format. |
| `vcorp_sysadmin.pub` | Public key for the sysadmin account and router bootstrap. |

### `infrastructure/bash/`

| File | Functionality |
| --- | --- |
| `common.sh` | Sets shared VirtualBox, RouterOS, path, and key settings; defines logging helpers and an SSH availability check. |
| `router_base.sh` | Provides functions to download the CHR image, create and configure router VMs and network interfaces, bootstrap RouterOS over SSH, and apply router configuration. |
| `deploy_routers.sh` | Defines the four lab routers (`mikrotik0` through `mikrotik3`), their internal networks, IP addresses, gateways, and NAT settings, then creates them. |
| `del_vbox_group.sh` | Deletes VirtualBox VMs in a selected group and its subgroups. It supports selecting the router group or the root group. |
| `vm_lib.sh` | Shared VM helpers: VM state, ISO download and SHA256 check, file templates, SSH to templates and to internal hosts through `mikrotik0`. |
| `create_templates.sh` | Activity 2, phase 1 (`make create_templates`): builds the Debian server and desktop templates unattended and takes their `base` snapshot. |
| `deploy_equipment.sh` | Activity 2, phase 2 (`make deploy_equipment`): linked clones from `configs/address-plan.tsv`, boot check over the serial console, and pve01. |
| `proxmox_lib.sh` | Prepares the Proxmox VE automated-installation ISO and installs pve01 with nested virtualization. |
| `validate_equipment.sh` | Activity 2 checks (`make validate-equipment`); saves evidence to `docs/evidencies/activitat-02/`. |
| `delete_equipment.sh` | Deletes the equipment VMs or the Debian templates by name. |
| `remote/template_report.sh` | Runs inside a template during the build and reports users, keys, DHCP, packages and services. |
| `validate_routers.sh` | Activity 1 checks (`make validate-routers`): VM state, NIC/network mapping, SSH keys, pings from `mikrotik0`. Saves the output to `docs/evidencies/activitat-01/`. |

### `docs/`

| File | Functionality |
| --- | --- |
| `components.md` | Describes the repository structure and the purpose of its main files. |
| `activitat-01.md` | Delegation 28 addressing plan, design decisions, problems fixed and validation for activity 1. |
| `activitat-02.md` | Activity 2: templates, linked clones, pve01, versions, validation and incidents. |
| `activitat-03.md` | Activity 3: Ansible start/stop of the routers and the WireGuard VPN (addressing, firewall, tests). |
| `disseny-xarxa-delegacio28.pdf` | Updated logical and physical network design (generated by `disseny-xarxa/genera_pdf.py` from `configs/address-plan.tsv`). |
| `statement.html` | Contains the assignment scenario, requirements, and project details. |

### `artifacts/images/chr/`

| File | Functionality |
| --- | --- |
| `.gitkeep` | Keeps the output directory in Git when it has no generated images. Downloaded disk images and other generated files are local outputs and are not committed. |

## Typical workflow

1. Copy `.env.example` to `.env` and customize local paths if needed.
2. Run `make ssh-keys` to create the SSH key pairs.
3. Run `make deploy-routers` to download the CHR image when needed and create the lab routers.
4. Use `make delete-routers` or `make reset-routers` to remove or recreate the router group.
5. Run `make create_templates`, `make deploy_equipment` and `make validate-equipment` for activity 2.
6. Run `make start-routers`, `make configure-wireguard` and `sudo automation/ansible/tests/test_vpn_client.sh` for activity 3.
