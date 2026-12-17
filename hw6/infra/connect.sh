#!/usr/bin/env bash
set -euo pipefail
exec ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="${IDP_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}" team35@171.22.73.82 "$@"
