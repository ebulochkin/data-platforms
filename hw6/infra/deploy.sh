#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
case "$#:${1:-}" in
    0:) ../../hw5/infra/deploy.sh ;;
    1:--skip-previous) ;;
    *) echo "Использование: $0 [--skip-previous]" >&2; exit 2 ;;
esac
# Во временный каталог SSH-сессии передаются только скрипт и SQL.
COPYFILE_DISABLE=1 tar --no-xattrs -czf - load.sh load.sql | ./connect.sh '
    set -eu
    work=$(mktemp -d)
    trap '\''rm -f -- "$work/load.sh" "$work/load.sql"; rmdir "$work"'\'' EXIT
    tar -xzf - -C "$work"
    cd "$work"
    bash load.sh
'
