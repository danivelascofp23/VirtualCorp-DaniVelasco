# VirtualCorp

VirtualCorp is a virtual networking lab for designing and deploying a branch office network. It uses MikroTik RouterOS CHR virtual machines on VirtualBox and automates their setup with shell scripts and Make.

Read the [full project statement](docs/statement.html) for the scenario, requirements, and detailed assignment.

## Getting started

### 1. Install prerequisites

Install GNU Make, VirtualBox with `VBoxManage`, `curl`, `unzip`, `xorriso`, `openssl`, and the OpenSSH client. Make sure hardware virtualization is enabled on the host.

### 2. Adapt the environment

From the project root, create the local Make configuration and edit it for your machine:

```bash
cp .env.example .env
```

Update paths such as `PROJECT_ROOT`, `ARTIFACTS_DIR`, `CONFIGS_DIR`, and the SSH key directories as needed, and set `ROUTER_SYSADMIN_PASSWORD` (required, never committed). The `.env` file uses GNU Make assignments and is ignored by Git.

### 3. Create the routers

Run `make` to display the available targets. Generate your personal SSH keys, then deploy the routers. `configs/ssh/vcorp_auditor.pub` is the teacher's public key: it is not generated and must not be replaced. Both your `vcorp_sysadmin` key and the teacher's key are authorized for the `sysadmin` user on every router.

```bash
make ssh-keys && make deploy-routers
```

The deployment downloads the RouterOS CHR disk image when it is missing and creates `mikrotik0` through `mikrotik3` in VirtualBox.

### 4. Check the lab

Confirm that all four VMs appear in VirtualBox, under the `/VirtualCorp/Routers` group. Open each router's console and check that it can reach the other routers' transit addresses:

| Router | Transit address |
| --- | --- |
| `mikrotik0` | `10.28.0.225` |
| `mikrotik1` | `10.28.0.226` |
| `mikrotik2` | `10.28.0.230` |
| `mikrotik3` | `10.28.0.234` |

From each router, ping the other three addresses. For example:

```text
ping 10.28.0.226 count=4
```

Then check internet connectivity from each router:

```text
ping 1.1.1.1 count=4
```

The lab is ready when all four routers can reach one another and each can reach the internet.

To run the automated checks from the host and save the output as evidence under `docs/evidencies/activitat-01/`:

```bash
make validate-routers
```

It checks VM state, NIC/network mapping, IP addresses, both authorized SSH keys, and pings from every router to the other three, to a public IP and to a domain name. Only `mikrotik0` has a NAT interface, so the internal routers are reached by jumping through it (`mikrotik0` has `/ip ssh forwarding-enabled=local`). Add this to `~/.ssh/config` and connect with `ssh vcorp-mikrotik1`:

```text
# Proxmox VE node (activity 2): before "Host vcorp-*", because the first User wins.
Host vcorp-pve01
    HostName 10.28.0.133
    User root
    ProxyJump vcorp-mikrotik0

Host vcorp-*
    User sysadmin
    IdentityFile ~/.ssh/vcorp_sysadmin
    IdentitiesOnly yes
    # The routers get new host keys on every redeploy: keep them apart and
    # delete this file after running reset-routers.
    UserKnownHostsFile ~/.ssh/known_hosts_vcorp
    StrictHostKeyChecking accept-new

Host vcorp-mikrotik0
    HostName 127.0.0.1
    Port 2200

Host vcorp-mikrotik1 vcorp-mikrotik2 vcorp-mikrotik3
    ProxyJump vcorp-mikrotik0

Host vcorp-mikrotik1
    HostName 10.28.0.226
Host vcorp-mikrotik2
    HostName 10.28.0.230
Host vcorp-mikrotik3
    HostName 10.28.0.234

```

`vcorp-pve01` reaches the Proxmox VE node (activity 2); its web interface is at `https://10.28.0.133:8006` (for example through `ssh -L 8006:10.28.0.133:8006 vcorp-mikrotik0`).

### 5. Templates and equipment (activity 2)

Set `DEBIAN_SYSADMIN_PASSWORD` and `PVE_ROOT_PASSWORD` in `.env` (console passwords, never committed; SSH access uses keys only). The host also needs `xorriso`, `openssl` and `curl`. The ISO versions are pinned in `configs/versions.conf` and the equipment is defined in `configs/address-plan.tsv`.

```bash
make create_templates      # Debian 13 server and desktop templates, unattended (preseed)
make deploy_equipment      # linked clones of the templates + pve01 (Proxmox VE, unattended)
make validate-equipment    # checks and evidence in docs/evidencies/activitat-02/
```

`make delete-equipment` deletes the equipment VMs and `make delete-templates` the templates (delete the equipment first: linked clones depend on them). Routers are never touched.

### 6. Ansible and WireGuard VPN (activity 3)

Install `ansible` (with the `community.routeros` and `ansible.netcommon` collections: `ansible-galaxy collection install ansible.netcommon community.routeros` if your package lacks them), `python3-paramiko` and `wireguard-tools`. Run Ansible from `automation/ansible` (or use the Makefile targets):

```bash
make start-routers          # ansible-playbook playbooks/start_routers.yml
make stop-routers           # ansible-playbook playbooks/stop_routers.yml
make configure-wireguard    # ansible-playbook playbooks/configure_wireguard.yml
sudo automation/ansible/tests/test_vpn_client.sh   # client test (needs root for wg-quick)
```

VPN addressing (variables in `automation/ansible/inventories/group_vars/all/wireguard.yml`):

| Item | Value |
| --- | --- |
| Tunnel network | `10.28.10.0/24` (mikrotik0 `10.28.10.1`, client `admin01` `10.28.10.2`) |
| Server | `mikrotik0`, interface `wg-vcorp`, UDP port `51820` |
| Endpoint | `127.0.0.1:51820`, VirtualBox NAT UDP forward to mikrotik0 (local client only) |
| AllowedIPs (split tunnel) | `10.28.10.0/24`, `10.28.0.128/26` (privada), `10.28.0.192/27` (DMZ), `10.28.0.224/28` (router links) |
| Firewall (mikrotik0) | input: UDP 51820 from ether1, ICMP and SSH from the tunnel, drop the rest from the tunnel; forward: tunnel to the authorized list only, drop the rest |
| Return routes | RIP (`redistribute=connected`) announces `10.28.10.0/24` to mikrotik1-3; no NAT |

The client private key and configuration file are generated in `artifacts/vpn/` (mode 0600, ignored by Git): import it and bring the tunnel up with `sudo install -m 600 artifacts/vpn/vcorp-admin01.conf /etc/wireguard/` and `sudo wg-quick up vcorp-admin01` (Ubuntu's AppArmor profile only lets `wg-quick` read `/etc/wireguard`). Never commit them.

This repository belongs to delegation 28 (`10.28.0.0/16`). See [docs/activitat-01.md](docs/activitat-01.md) for the addressing plan, decisions and validation of activity 1, [docs/activitat-02.md](docs/activitat-02.md) for activity 2, [docs/activitat-03.md](docs/activitat-03.md) for activity 3 and [docs/disseny-xarxa-delegacio28.pdf](docs/disseny-xarxa-delegacio28.pdf) for the network design.
