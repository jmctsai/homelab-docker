#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

# Load .env
if [ -f "$ENV_FILE" ]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
else
    echo "Missing env file: $ENV_FILE"
    exit 1
fi

CIFS_CREDENTIALS_FILE="${CIFS_CREDENTIALS_FILE:-/root/.smbServer}"

# Ensure clients exist
dpkg -s nfs-common >/dev/null 2>&1 || sudo apt install -y nfs-common
dpkg -s cifs-utils >/dev/null 2>&1 || sudo apt install -y cifs-utils

# -------------------------
# Helper functions
# -------------------------

list_mounts() {
    echo "=== NFS Mounts ==="
    for entry in "${NFS_MOUNTS[@]}"; do
        local mountpoint="${entry##*:}"
        mount | grep -E "on ${mountpoint} type nfs" || echo "Not mounted: $mountpoint"
    done

    echo ""
    echo "=== CIFS Mounts ==="
    for entry in "${CIFS_MOUNTS[@]}"; do
        local mountpoint="${entry##*:}"
        mount | grep -E "on ${mountpoint} type cifs" || echo "Not mounted: $mountpoint"
    done
}

remove_nfs_entry() {
    local entry="$1"
    local export="${entry%%:*}"

    if grep -qs "^$NFS_SERVER:$export[[:space:]]" /etc/fstab; then
        echo "→ Removing NFS from fstab: $export"
        sudo sed -i "\|$NFS_SERVER:$export[[:space:]]|d" /etc/fstab
    else
        echo "→ Not in fstab: $export"
    fi
}

remove_cifs_entry() {
    local entry="$1"
    local share="${entry%%:*}"

    if grep -qs "^//$CIFS_SERVER/$share[[:space:]]" /etc/fstab; then
        echo "→ Removing CIFS from fstab: $share"
        sudo sed -i "\|//$CIFS_SERVER/$share[[:space:]]|d" /etc/fstab
    else
        echo "→ Not in fstab: $share"
    fi
}

unmount_all() {
    echo "=== Unmounting NFS ==="
    for entry in "${NFS_MOUNTS[@]}"; do
        local mountpoint="${entry##*:}"

        if mountpoint -q "$mountpoint"; then
            echo "→ Unmounting $mountpoint"
            sudo umount "$mountpoint"
        else
            echo "→ Not mounted: $mountpoint"
        fi

        remove_nfs_entry "$entry"
    done

    echo ""
    echo "=== Unmounting CIFS ==="
    for entry in "${CIFS_MOUNTS[@]}"; do
        local mountpoint="${entry##*:}"

        if mountpoint -q "$mountpoint"; then
            echo "→ Unmounting $mountpoint"
            sudo umount "$mountpoint"
        else
            echo "→ Not mounted: $mountpoint"
        fi

        remove_cifs_entry "$entry"
    done

    echo "Reloading systemd daemon..."
    sudo systemctl daemon-reload
}

add_nfs_entry() {
    local entry="$1"
    local export="${entry%%:*}"
    local mountpoint="${entry##*:}"

    sudo mkdir -p "$mountpoint"

    local line="$NFS_SERVER:$export $mountpoint nfs ${NFS_OPTIONS} 0 0"

    if grep -qs "^$NFS_SERVER:$export[[:space:]]" /etc/fstab; then
        echo "→ NFS already in fstab: $export"
    else
        echo "→ Adding NFS: $export → $mountpoint"
        echo "$line" | sudo tee -a /etc/fstab >/dev/null
    fi
}

# The password goes in a root-only file, because every user can read /etc/fstab.
write_cifs_credentials() {
    if [ -n "$CIFS_USERNAME" ] && [ -n "$CIFS_PASSWORD" ]; then
        printf "username=%s\npassword=%s\n" "$CIFS_USERNAME" "$CIFS_PASSWORD" |
            sudo install -m 600 -o root -g root /dev/stdin "$CIFS_CREDENTIALS_FILE"
        echo "→ Saved CIFS credentials to $CIFS_CREDENTIALS_FILE"
    elif sudo test -f "$CIFS_CREDENTIALS_FILE"; then
        sudo chmod 600 "$CIFS_CREDENTIALS_FILE"
        echo "→ Using existing $CIFS_CREDENTIALS_FILE"
    else
        echo "Set CIFS_USERNAME and CIFS_PASSWORD in $ENV_FILE"
        exit 1
    fi
}

add_cifs_entry() {
    local entry="$1"
    local share="${entry%%:*}"
    local mountpoint="${entry##*:}"

    sudo mkdir -p "$mountpoint"

    local line="//$CIFS_SERVER/$share $mountpoint cifs credentials=$CIFS_CREDENTIALS_FILE,${CIFS_OPTIONS} 0 0"

    if grep -qs "^//$CIFS_SERVER/$share[[:space:]]" /etc/fstab; then
        echo "→ CIFS already in fstab: $share"
    else
        echo "→ Adding CIFS: $share → $mountpoint"
        echo "$line" | sudo tee -a /etc/fstab >/dev/null
    fi
}

mount_all() {
    echo "=== Configuring NFS mounts ==="
    for entry in "${NFS_MOUNTS[@]}"; do
        add_nfs_entry "$entry"
    done

    echo ""
    echo "=== Configuring CIFS mounts ==="
    if [ "${#CIFS_MOUNTS[@]}" -gt 0 ]; then write_cifs_credentials; fi
    for entry in "${CIFS_MOUNTS[@]}"; do
        add_cifs_entry "$entry"
    done

    echo ""
    echo "Running mount -a..."
    sudo mount -a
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
    3) list_mounts ;;
    4) unmount_all; mount_all ;;
    *) echo "Invalid choice"; exit 1 ;;
esac
