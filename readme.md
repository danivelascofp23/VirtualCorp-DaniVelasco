# VirtualCorp

VirtualCorp is a virtual networking lab for designing and deploying a branch office network. It uses MikroTik RouterOS CHR virtual machines on VirtualBox and automates their setup with shell scripts and Make.

Read the [full project statement](docs/statement.html) for the scenario, requirements, and detailed assignment.

## Getting started

### 1. Install prerequisites

Install GNU Make, VirtualBox with `VBoxManage`, `curl`, `unzip`, and the OpenSSH client. Make sure hardware virtualization is enabled on the host.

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

This repository belongs to delegation 28 (`10.28.0.0/16`). See [docs/activitat-01.md](docs/activitat-01.md) for the addressing plan, decisions and validation of activity 1.
