#!/usr/bin/env bash
# Ejecuta un playbook desde el controlador (hua-mon01).
# Uso: bash /vagrant/scripts/ejecutar-ansible.sh site.yml [opciones de ansible-playbook]
set -euo pipefail
# La carpeta compartida de VMware es "world-writable"; por eso se indica ansible.cfg de forma explícita.
export ANSIBLE_CONFIG=/vagrant/ansible/ansible.cfg
export ANSIBLE_FORCE_COLOR=1
cd /vagrant/ansible
ansible-playbook "$@"
