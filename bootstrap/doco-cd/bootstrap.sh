#!/usr/bin/env bash
# One-time install of doco-cd on core, adapted from examples/self-updating/bootstrap.sh
# in kimdre/doco-cd. Afterwards doco-cd updates itself from this repo.
#
# Needs /opt/appdata/doco-cd/docker (Docker contexts) and /opt/appdata/doco-cd/ssh (SSH key).
# Usage: bootstrap.sh [branch]
set -euo pipefail

branch=${1:-main}
compose=$(dirname "${BASH_SOURCE[0]}")/compose.yaml
image=$(awk '$1 == "image:" { print $2; exit }' "$compose")
[[ $image == ghcr.io/kimdre/doco-cd:* ]] || { echo "ERROR: no doco-cd image in $compose" >&2; exit 1; }

if [[ -n $(docker ps -aq --filter label=com.docker.compose.project=doco-cd) ]]; then
    echo "ERROR: doco-cd is already installed" >&2
    exit 1
fi

docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v /opt/appdata/doco-cd/data:/data \
    -v /opt/appdata/doco-cd/docker:/root/.docker:ro \
    -v /opt/appdata/doco-cd/ssh:/root/.ssh:ro \
    -e TZ=America/Vancouver \
    -e SELF_UPDATE_ENABLED=true \
    -e POLL_CONFIG="- url: https://github.com/jmctsai/homelab-docker.git
  reference: $branch" \
    "$image" apply-self --bootstrap
