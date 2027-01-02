#!/usr/bin/env bash
# Sets up the NAS shares from .env in /etc/fstab. To fix a dropped connection, use `just remount <path>`.
set -euo pipefail

[ "$(id -u)" = 0 ] || exec sudo "$0" "$@"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env}"

# shellcheck source=scripts/nfs/shares.sh
source "$SCRIPT_DIR/shares.sh"

NFS_MOUNTS=()
CIFS_MOUNTS=()
if [ -f "$ENV_FILE" ]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
else
    echo "Missing env file: $ENV_FILE"
    exit 1
fi

CIFS_CREDENTIALS_FILE="${CIFS_CREDENTIALS_FILE:-/root/.smbServer}"

# Ensure clients exist
dpkg -s nfs-common >/dev/null 2>&1 || apt install -y nfs-common
dpkg -s cifs-utils >/dev/null 2>&1 || apt install -y cifs-utils

# The fstab line and mountpoint of every share in .env
LINES=()
MOUNTPOINTS=()
for entry in "${NFS_MOUNTS[@]}"; do
    MOUNTPOINTS+=("${entry##*:}")
    LINES+=("$NFS_SERVER:${entry%%:*} ${entry##*:} nfs $NFS_OPTIONS 0 0")
done
for entry in "${CIFS_MOUNTS[@]}"; do
    MOUNTPOINTS+=("${entry##*:}")
    LINES+=("//$CIFS_SERVER/${entry%%:*} ${entry##*:} cifs credentials=$CIFS_CREDENTIALS_FILE,$CIFS_OPTIONS 0 0")
done

# -------------------------
# Helper functions
# -------------------------

# The password goes in a root-only file, because every user can read /etc/fstab.
write_cifs_credentials() {
    if [ -n "${CIFS_USERNAME:-}" ] && [ -n "${CIFS_PASSWORD:-}" ]; then
        printf "username=%s\npassword=%s\n" "$CIFS_USERNAME" "$CIFS_PASSWORD" |
            install -m 600 -o root -g root /dev/stdin "$CIFS_CREDENTIALS_FILE"
        echo "→ Saved CIFS credentials to $CIFS_CREDENTIALS_FILE"
    elif [ -f "$CIFS_CREDENTIALS_FILE" ]; then
        chmod 600 "$CIFS_CREDENTIALS_FILE"
        echo "→ Using existing $CIFS_CREDENTIALS_FILE"
    else
        echo "Set CIFS_USERNAME and CIFS_PASSWORD in $ENV_FILE"
        exit 1
    fi
}

# Replaces the line of each share in .env, or removes it. Other lines stay as they are.
update_fstab() {
    local action=$1 new i backup errors
    new=$(mktemp)
    cp "$FSTAB" "$new"
    for i in "${!LINES[@]}"; do
        line="${LINES[$i]}" awk -v path="${MOUNTPOINTS[$i]}" -v action="$action" '
            $1 !~ /^#/ && $2 == path { if (action == "set" && !done) print ENVIRON["line"]; done = 1; next }
            { print }
            END { if (action == "set" && !done) print ENVIRON["line"] }
        ' "$new" >"$new.next"
        mv "$new.next" "$new"
    done

    if cmp -s "$FSTAB" "$new"; then
        echo "→ $FSTAB is already up to date"
    elif findmnt --verify --tab-file "$FSTAB" >/dev/null 2>&1 && ! errors=$(findmnt --verify --tab-file "$new" 2>&1); then
        rm "$new"
        echo "$errors"
        echo "The new fstab has errors, so $FSTAB was not changed."
        exit 1
    else
        backup="$FSTAB.$(date +%Y-%m-%d_%H%M%S)"
        cp -p --backup=numbered "$FSTAB" "$backup"
        cat "$new" >"$FSTAB"
        echo "→ Updated $FSTAB (previous version: $backup)"
    fi
    rm "$new"
    systemctl daemon-reload
}

# Stops before anything is changed if a share is in use
require_unused() {
    local path users busy=0
    for path in "${MOUNTPOINTS[@]}"; do
        users=$(containers_using "$path") || { echo "Cannot list the containers, so nothing was changed."; exit 1; }
        users+=$(processes_using "$path" | sed 's/^/\n/')
        users=$(sed '/^$/d' <<<"$users")
        if [ -n "$users" ]; then
            printf '%s is in use by:\n%s\n' "$path" "$users"
            busy=1
        fi
    done
    if [ "$busy" = 1 ]; then
        echo "Nothing was changed. Stop these first."
        exit 1
    fi
}

mount_all() {
    local path
    for path in "${MOUNTPOINTS[@]}"; do
        # A dead share cannot be read, but its folder exists
        has_any_mount "$path" || mkdir -p "$path"
    done
    if [ "${#CIFS_MOUNTS[@]}" -gt 0 ]; then write_cifs_credentials; fi
    update_fstab set
    for path in "${MOUNTPOINTS[@]}"; do
        if is_mounted "$path"; then
            echo "→ Already mounted: $path (to apply changed options, choose remount)"
        else
            reconnect "$path"
        fi
    done
    echo ""
    check_shares
}

remount_all() {
    local path
    require_unused
    if [ "${#CIFS_MOUNTS[@]}" -gt 0 ]; then write_cifs_credentials; fi
    update_fstab set
    for path in "${MOUNTPOINTS[@]}"; do
        mkdir -p "$path" 2>/dev/null || true
        reconnect "$path"
    done
    echo ""
    check_shares
}

unmount_all() {
    local path
    require_unused
    for path in "${MOUNTPOINTS[@]}"; do
        systemctl stop "$(automount_unit "$path")" 2>/dev/null || true
        if has_any_mount "$path"; then umount "$path"; fi
        echo "→ Unmounted $path"
    done
    update_fstab remove
}

# -------------------------
# Interactive Menu
# -------------------------

echo ""
echo "Select an option:"
echo "1) Mount all"
echo "2) Unmount all"
echo "3) List mounts"
echo "4) Remount"
echo ""

read -rp "Enter choice: " choice

case "$choice" in
    1) mount_all ;;
    2) unmount_all ;;
    3) check_shares ;;
    4) remount_all ;;
    *) echo "Invalid choice"; exit 1 ;;
esac
