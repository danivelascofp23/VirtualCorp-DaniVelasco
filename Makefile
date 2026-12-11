ifeq ($(wildcard .env),)
$(error Missing .env; create it from .env.example with: cp .env.example .env)
endif

include .env

export PROJECT_ROOT ARTIFACTS_DIR CONFIGS_DIR SSH_PUBLIC_KEY_DIR SSH_PRIVATE_KEY_DIR
export ROUTEROS_VERSION ROUTEROS_VDI_FILENAME ROUTEROS_VDI_PATH ROUTEROS_BOX_NAME ROUTEROS_BOX_FILE
export VBOX_ROOT_GROUP VM_ROUTERS_GROUP VM_TEMPLATES_GROUP VBOXMANAGE_BIN
export ROUTER_SYSADMIN_PASSWORD
export DEBIAN_SYSADMIN_PASSWORD PVE_ROOT_PASSWORD

BASH_DIR := $(PROJECT_ROOT)/infrastructure/bash
BOOTSTRAP_DIR := $(PROJECT_ROOT)/automation/scripts/bootstrap
ANSIBLE_DIR := $(PROJECT_ROOT)/automation/ansible

.PHONY: help deploy-routers delete-routers reset-routers reset_routers validate-routers ssh-keys routeros-box \
	create_templates deploy_equipment validate-equipment delete-equipment delete-templates \
	start-routers stop-routers configure-wireguard

help:
	@printf '%s\n' \
	  'Targets:' \
	  '  deploy-routers  Create and configure the router VMs' \
	  '  delete-routers  Delete the router VM group' \
	  '  reset-routers   Delete and redeploy the router VMs' \
	  '  validate-routers Check VMs, NICs, SSH keys and connectivity' \
	  '  ssh-keys        Generate the project SSH keys' \
	  '  routeros-box    Build the RouterOS Vagrant box' \
	  '' \
	  'Activitat 2:' \
	  '  create_templates    Create the Debian server and desktop templates (unattended)' \
	  '  deploy_equipment    Deploy servers, printers, desktops (linked clones) and pve01 (Proxmox VE)' \
	  '  validate-equipment  Check templates, clones, networks, SSH keys and pve01' \
	  '  delete-equipment    Delete the deployed equipment VMs (keeps routers and templates)' \
	  '  delete-templates    Delete the Debian templates (delete the equipment first)' \
	  '' \
	  'Activitat 3 (Ansible, from automation/ansible):' \
	  '  start-routers       Start the four routers (idempotent)' \
	  '  stop-routers        Stop the four routers with ACPI (idempotent)' \
	  '  configure-wireguard Configure the WireGuard VPN on mikrotik0 and the client file' \
	  '  Client test: sudo automation/ansible/tests/test_vpn_client.sh'

deploy-routers:
	"$(BASH_DIR)/deploy_routers.sh"

delete-routers:
	"$(BASH_DIR)/del_vbox_group.sh" --routers

reset-routers:
	"$(BASH_DIR)/del_vbox_group.sh" --routers
	"$(BASH_DIR)/deploy_routers.sh"

# Keep the original target name available for existing callers.
reset_routers: reset-routers

validate-routers:
	"$(BASH_DIR)/validate_routers.sh"

ssh-keys:
	"$(BOOTSTRAP_DIR)/create_ssh_keys.sh"

routeros-box:
	"$(BOOTSTRAP_DIR)/create_mikrotik_box.sh"

# --- Activitat 2 ---------------------------------------------------------------

create_templates:
	"$(BASH_DIR)/create_templates.sh"

deploy_equipment:
	"$(BASH_DIR)/deploy_equipment.sh"

validate-equipment:
	"$(BASH_DIR)/validate_equipment.sh"

delete-equipment:
	"$(BASH_DIR)/delete_equipment.sh" --equipment

delete-templates:
	"$(BASH_DIR)/delete_equipment.sh" --templates

# --- Activitat 3 ---------------------------------------------------------------

start-routers:
	cd "$(ANSIBLE_DIR)" && ansible-playbook playbooks/start_routers.yml

stop-routers:
	cd "$(ANSIBLE_DIR)" && ansible-playbook playbooks/stop_routers.yml

configure-wireguard:
	cd "$(ANSIBLE_DIR)" && ansible-playbook playbooks/configure_wireguard.yml
