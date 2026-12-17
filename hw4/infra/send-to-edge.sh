#!/usr/bin/env bash
# Общая доставка ДЗ4 и ДЗ5. На edge сохраняем структуру относительных путей.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
export ANSIBLE_CONFIG="$PWD/hw4/infra/ansible.cfg"
case "$1" in
    4) project=spark-ansible ;;
    5) project=prefect-ansible ;;
    *) exit 2 ;;
esac
for inventory in hw1/infra/{control-inventory,edge/inventory}.ini; do
    [[ -s "$inventory" ]] || { echo "Заполните $inventory из ДЗ1" >&2; exit 1; }
done
archive=$(mktemp)
trap 'rm -f -- "$archive"' EXIT
dirs=()
for ((i=1; i<=$1; i++)); do dirs+=("hw$i/infra/edge"); done
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$archive" --exclude=.cache --exclude=.DS_Store --exclude=__pycache__ "${dirs[@]}"
ansible-playbook hw4/infra/edge-deploy.yml -e "stage=hw$1" -e "project=$project" -e "archive=$archive"
