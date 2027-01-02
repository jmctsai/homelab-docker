#!/usr/bin/env bash
# Checks or reconnects the NAS shares listed in /etc/fstab. Never changes /etc/fstab.
#   shares.sh check           test that every share responds
#   shares.sh remount <path>  reconnect one share, for example /docker
# mount.sh also uses the functions in this file.

FSTAB=${FSTAB:-/etc/fstab}

# Prints "source mountpoint type options" for each NAS share
nas_entries() {
    awk '$1 !~ /^#/ && $3 ~ /^(nfs4?|cifs)$/ { print $1, $2, $3, $4 }' "$FSTAB"
}

automount_unit() { systemd-escape --path --suffix=automount "$1"; }

# /proc/mounts can be read even when the NAS does not respond
is_mounted() { awk -v p="$1" '$2 == p && $3 ~ /^(nfs4?|cifs)$/ { f = 1 } END { exit !f }' /proc/mounts; }
has_any_mount() { awk -v p="$1" '$2 == p { f = 1 } END { exit !f }' /proc/mounts; }

# Opening the folder also triggers the automount. A dead share fails or runs into the time limit.
responds() { timeout -k 2 20 ls "$1" >/dev/null 2>&1 && is_mounted "$1"; }

# Running containers that mount the share or a folder in it
containers_using() {
    local ids
    command -v docker >/dev/null || return 0
    ids=$(docker ps -q) || return 1
    [ -n "$ids" ] || return 0
    # shellcheck disable=SC2086
    docker inspect -f '{{$n := .Name}}{{range .Mounts}}{{$n}}{{"\t"}}{{.Source}}{{"\n"}}{{end}}' $ids |
        awk -F '\t' -v p="$1" '$2 == p || index($2, p "/") == 1 { sub("^/", "", $1); print $1 }' | sort -u
}

# Other programs with a file or their working folder on the share
processes_using() {
    local link target pid
    for link in /proc/[0-9]*/cwd /proc/[0-9]*/fd/*; do
        target=$(readlink "$link" 2>/dev/null) || continue
        case "$target/" in
            "$1"/*) pid=${link#/proc/}; pid=${pid%%/*}; echo "$(cat "/proc/$pid/comm" 2>/dev/null) ($pid)" ;;
        esac
    done | sort -u
}

# Drops the old connection, even a dead one, and starts the automount again
reconnect() {
    local path=$1 unit
    unit=$(automount_unit "$path")
    for _ in 1 2 3 4; do
        has_any_mount "$path" || break
        umount -l "$path" 2>/dev/null || break
    done
    systemctl daemon-reload
    systemctl reset-failed "${unit%.automount}.mount" "$unit" 2>/dev/null || true
    if systemctl cat "$unit" >/dev/null 2>&1; then
        systemctl restart "$unit"
    else
        mount "$path"
    fi
}

check_shares() {
    local path type failed=0
    while read -r _ path type _; do
        if responds "$path"; then
            echo "ok              $path ($type)"
        else
            echo "NOT RESPONDING  $path ($type), try: just remount $path"
            failed=1
        fi
    done < <(nas_entries)
    return "$failed"
}

# Connects to the NAS in a temporary folder, so apps are not stopped while it still refuses
nas_accepts() {
    local dir rc=0
    dir=$(mktemp -d)
    timeout -k 2 30 mount -t "$2" -o "$3" "$1" "$dir" || rc=1
    if mountpoint -q "$dir"; then umount "$dir" || umount -l "$dir"; fi
    rmdir "$dir"
    return "$rc"
}

remount_share() {
    local path=${1%/} entry source type options answer containers processes
    entry=$(nas_entries | awk -v p="$path" '$2 == p' | head -n 1)
    [ -n "$entry" ] || { echo "$path is not a NAS share in $FSTAB" >&2; return 1; }
    read -r source _ type options <<<"$entry"

    if ! nas_accepts "$source" "$type" "$options"; then
        echo "The NAS does not accept the connection, so nothing was changed." >&2
        echo "After a change to an NFS rule, turn NFS off and on in DSM: Control Panel > File Services > NFS." >&2
        return 1
    fi

    containers=$(containers_using "$path") || { echo "Cannot list the containers, so nothing was changed." >&2; return 1; }
    processes=$(processes_using "$path")
    [ -z "$processes" ] || printf 'Programs using %s, which may lose unsaved data:\n%s\n' "$path" "$processes"
    [ -z "$containers" ] || printf 'Containers that will be stopped and started again:\n%s\n' "$containers"
    if [ -n "$processes$containers" ]; then
        read -rp "Continue? [y/N] " answer || answer=""
        [[ $answer == [yY] ]] || { echo "Nothing was changed."; return 1; }
    fi

    # A running container would stay on the old connection
    # shellcheck disable=SC2086
    [ -z "$containers" ] || docker stop -t 60 $containers
    if reconnect "$path" && responds "$path"; then
        echo "$path is connected"
    else
        echo "$path still does not respond" >&2
        # shellcheck disable=SC2086
        [ -z "$containers" ] || echo "Still stopped. Once it works, run: docker start" $containers >&2
        return 1
    fi
    # shellcheck disable=SC2086
    [ -z "$containers" ] || docker start $containers
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    [ "$(id -u)" = 0 ] || exec sudo "$0" "$@"
    case "${1:-}" in
        check) check_shares ;;
        remount) remount_share "${2:?Usage: shares.sh remount <path>}" ;;
        *) echo "Usage: shares.sh check | remount <path>" >&2; exit 1 ;;
    esac
fi
