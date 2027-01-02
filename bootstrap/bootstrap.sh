#!/usr/bin/env bash
# One-time install of doco-cd on core, adapted from examples/self-updating/bootstrap.sh
# in kimdre/doco-cd. Afterwards doco-cd updates itself from this repo.
#
# Needs these folders in /opt/appdata/doco-cd: docker (Docker contexts), ssh (SSH key) and
# env (settings and secrets for the apps).
# It watches the branch in poll-config.yaml.
set -euo pipefail

dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
image=$(awk '$1 == "image:" { print $2; exit }' "$dir/compose.yaml")
[[ $image == ghcr.io/kimdre/doco-cd:* ]] || { echo "ERROR: no doco-cd image in $dir/compose.yaml" >&2; exit 1; }

if [[ -n $(docker ps -aq --filter label=com.docker.compose.project=doco-cd) ]]; then
    echo "ERROR: doco-cd is already installed" >&2
    exit 1
fi

docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v "$dir/poll-config.yaml:/poll-config.yaml:ro" \
    -v /opt/appdata/doco-cd/data:/data \
    -v /opt/appdata/doco-cd/docker:/root/.docker:ro \
    -v /opt/appdata/doco-cd/ssh:/root/.ssh:ro \
    -v /opt/appdata/doco-cd/env:/env:ro \
    -v /root/homelab-docker/deployments:/deployments:ro \
    -e TZ=America/Vancouver \
    -e SELF_UPDATE_ENABLED=true \
    -e POLL_CONFIG_FILE=/poll-config.yaml \
    "$image" apply-self --bootstrap
