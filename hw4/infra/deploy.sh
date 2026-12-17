#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
case "$#:${1:-}" in
    0:) ../../hw3/infra/deploy.sh ;;
    1:--skip-previous) ;;
    *) echo "Использование: $0 [--skip-previous]" >&2; exit 2 ;;
esac
exec ../../hw4/infra/send-to-edge.sh 4
