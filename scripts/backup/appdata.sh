#!/usr/bin/env bash
# Back up /opt/appdata and this repo's .env files to the NAS without stopping apps.
#
# SQLite databases are copied with SQLite's online backup, checked, and stored in
# place of the live files. Postgres/MariaDB data is NOT safe to back up this way:
# dump those databases instead.
#
# Output: $BACKUP_ROOT/<hostname>/<date>_<time>.tar.zst (newest $KEEP are kept)
set -euo pipefail
umask 077

APPDATA=/opt/appdata
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
NAS_MOUNT=${NAS_MOUNT:-/docker}
BACKUP_ROOT=${BACKUP_ROOT:-$NAS_MOUNT/backup/appdata}
KEEP=${KEEP:-7}

die() { echo "ERROR: $*" >&2; exit 1; }

exec 9>/run/lock/appdata-backup.lock
flock -n 9 || die "another backup is running"

for c in python3 tar zstd; do command -v "$c" >/dev/null || die "$c is not installed"; done
[[ $KEEP =~ ^[1-9][0-9]*$ ]] || die "KEEP must be a positive number"
[[ -d $APPDATA ]] || { echo "No $APPDATA on this host, nothing to do"; exit 0; }

# Never write to the local disk because the NAS is missing.
ls "$NAS_MOUNT" >/dev/null || die "$NAS_MOUNT is not reachable"
findmnt -n -t nfs,nfs4,cifs "$NAS_MOUNT" >/dev/null || die "$NAS_MOUNT is not a network mount"
case "$(realpath -m "$BACKUP_ROOT")/" in
    "$(realpath "$NAS_MOUNT")"/*) ;;
    *) die "$BACKUP_ROOT is not inside $NAS_MOUNT" ;;
esac

# A running Postgres/MySQL data directory would be copied in a broken state.
unsafe=$(find "$APPDATA" \( -name PG_VERSION -o -name ibdata1 \) -printf '%h\n' | sort -u)
[[ -z $unsafe ]] || echo "WARNING: not safely backed up, dump these databases instead:"$'\n'"$unsafe" >&2

dest=$BACKUP_ROOT/$(hostname)
mkdir -p "$dest"
chmod 700 "$BACKUP_ROOT" "$dest" # the NAS ignores umask
stage=$(mktemp -d /var/tmp/appdata-backup.XXXXXX)
out=$dest/$(date +%F_%H%M%S).tar.zst
trap 'rm -rf "$stage"; rm -f "$out.partial"' EXIT

# Copies go to $stage/sqlite; live files are listed in $stage/exclude.
python3 -I - "$APPDATA" "$stage" <<'PY'
import os, shutil, sqlite3, sys

appdata, stage = sys.argv[1:]
parent = os.path.dirname(appdata)
with open(f"{stage}/exclude", "w") as exclude, open(f"{stage}/list", "w") as listing:
    for root, _, files in os.walk(appdata):
        for name in files:
            src = os.path.join(root, name)
            if os.path.islink(src) or not os.path.isfile(src):
                continue
            try:
                with open(src, "rb") as f:
                    if f.read(16) != b"SQLite format 3\0":
                        continue
            except FileNotFoundError:
                continue  # temporary file that disappeared
            rel = os.path.relpath(src, parent)
            dst = f"{stage}/sqlite/{rel}"
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            source = sqlite3.connect(src, timeout=30)
            copy = sqlite3.connect(dst)
            source.backup(copy)
            source.close()
            copy.execute("PRAGMA journal_mode=DELETE")
            result = copy.execute("PRAGMA quick_check").fetchone()[0]
            copy.close()
            if result != "ok":
                sys.exit(f"ERROR: {src} failed its check: {result}")
            st = os.stat(src)
            os.chown(dst, st.st_uid, st.st_gid)
            shutil.copystat(src, dst)
            for suffix in ("", "-wal", "-shm", "-journal"):
                exclude.write(rel + suffix + "\n")
            listing.write(f"sqlite/{rel}\n")
            print(f"database ok: {rel}")
PY

(cd "$REPO" && find services scripts -name .env -type f) >"$stage/envs"

# tar exits 1 when a file (such as a log) changes while it is read: acceptable.
rc=0
tar --create --file="$out.partial" --zstd --numeric-owner --warning=no-file-changed \
    --transform='s,^sqlite/appdata,appdata,' \
    --anchored --no-wildcards --exclude-from="$stage/exclude" \
    -C "$(dirname "$APPDATA")" "$(basename "$APPDATA")" \
    --no-recursion -C "$stage" --files-from="$stage/list" \
    -C "$REPO" --files-from="$stage/envs" || rc=$?
((rc <= 1)) || die "tar failed with exit code $rc"

tar --list --file="$out.partial" --zstd >/dev/null || die "the archive is not readable"
chmod 600 "$out.partial"
mv "$out.partial" "$out"
echo "saved $out ($(du -h "$out" | cut -f1))"

find "$dest" -maxdepth 1 -type f -name '????-??-??_??????.tar.zst' | sort -r | tail -n "+$((KEEP + 1))" |
    while IFS= read -r old; do rm -- "$old" && echo "removed $old"; done
