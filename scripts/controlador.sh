#!/usr/bin/env bash
# Prepara hua-mon01 como controlador Ansible. Idempotente: puede ejecutarse N veces.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if ! command -v ansible-playbook >/dev/null 2>&1; then
  apt-get update -q
  # El paquete "ansible" de Debian 13 ya trae las colecciones community.general,
  # community.docker, community.zabbix, ansible.windows y community.windows.
  apt-get install -y -q ansible python3-winrm python3-ldap python3-requests python3-passlib python3-jmespath
fi

# Llave privada del laboratorio: se copia desde .secrets (no versionado) con permisos correctos
install -d -m700 -o vagrant -g vagrant /home/vagrant/.ssh
install -m600 -o vagrant -g vagrant /vagrant/.secrets/lab_ed25519 /home/vagrant/.ssh/lab_ed25519

ansible --version | head -1
