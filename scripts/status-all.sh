#!/usr/bin/env bash
# Shows the containers on every host. Only works on docker-doco, with the SSH access of doco-cd.
set -euo pipefail

[ "$(id -u)" = 0 ] || exec sudo "$0" "$@"

SSH_DIR=${SSH_DIR:-/opt/appdata/doco-cd/ssh}
if [ ! -f "$SSH_DIR/config" ]; then
    echo "Run this on docker-doco: only that host can reach the others." >&2
    exit 1
fi

dir=$(mktemp -d)
trap 'rm -r "$dir"' EXIT

# Docker always runs plain `ssh`. The config has the paths of the doco-cd container, so point it to the real files.
cat >"$dir/ssh" <<EOF
#!/bin/sh
exec /usr/bin/ssh -F "$SSH_DIR/config" -i "$SSH_DIR/doco-cd" -o UserKnownHostsFile="$SSH_DIR/known_hosts" \\
    -o BatchMode=yes -o ConnectTimeout=8 "\$@"
EOF
chmod +x "$dir/ssh"

list() { timeout -k 2 20 docker "$@" ps -a --format '{{.Names}}\t{{.Status}}'; }

# Hosts are read from doco-cd's SSH config, so a new host shows up by itself
mapfile -t hosts < <(awk '$1 == "Host" { print $2 }' "$SSH_DIR/config")
list >"$dir/this.out" 2>"$dir/this.err" || touch "$dir/this.failed" &
for host in "${hosts[@]}"; do
    PATH="$dir:$PATH" list -H "ssh://root@$host" >"$dir/$host.out" 2>"$dir/$host.err" || touch "$dir/$host.failed" &
done
wait

problems=()
for host in this "${hosts[@]}"; do
    name=$host
    [ "$host" != this ] || name="$(hostname) (this host)"
    echo "== $name"
    if [ -e "$dir/$host.failed" ]; then
        echo "NO ANSWER: $(grep . "$dir/$host.err" | tail -n 1 || true)"
        problems+=("$name: no answer")
    else
        sort "$dir/$host.out" | awk -F '\t' '{ printf "%-28s %s\n", $1, $2 }'
        while IFS=$'\t' read -r container status; do
            if [[ $status != Up* || $status == *"(unhealthy)"* || $status == *"(Paused)"* ]]; then
                problems+=("$name: $container, $status")
            fi
        done <"$dir/$host.out"
    fi
    echo
done

if [ "${#problems[@]}" = 0 ]; then
    echo "All containers are running, and none is unhealthy."
else
    echo "Needs attention:"
    printf '  %s\n' "${problems[@]}"
fi
