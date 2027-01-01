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
import os, shutil, sqlite3, sys, time

appdata, stage = sys.argv[1:]
parent = os.path.dirname(appdata)


def signature(src):
    sig = []
    for path in (src, src + "-wal", src + "-journal"):
        try:
            st = os.stat(path)
            sig.append((st.st_ino, st.st_size, st.st_mtime_ns))
        except FileNotFoundError:
            sig.append(None)
    return sig


def copy_locked(src, dst):
    """Copy a database its app keeps exclusively locked (Music Assistant).

    The copy only counts if no file changed while it was made; the copied WAL is
    then replayed when the copy is opened.
    """
    for _ in range(30):
        before = signature(src)
        time.sleep(0.1)  # a write in the same clock tick would not change mtime
        for suffix in ("", "-wal", "-journal"):
            if os.path.exists(dst + suffix):
                os.remove(dst + suffix)
            if os.path.exists(src + suffix):
                shutil.copyfile(src + suffix, dst + suffix)
        time.sleep(0.1)
        if signature(src) == before:
            return
        time.sleep(1)
    sys.exit(f"ERROR: {src} is locked and kept changing while it was copied")


def check(db):
    """quick_check every normal table. Virtual tables can need tokenizers that
    only the app has (Plex); their data is in normal tables, which are checked."""
    tables = db.execute("SELECT name FROM sqlite_master WHERE type='table' "
                        "AND sql NOT LIKE 'CREATE VIRTUAL%'").fetchall()
    for (table,) in tables:
        quoted = table.replace('"', '""')
        while True:
            try:
                result = db.execute(f'PRAGMA quick_check("{quoted}")').fetchone()[0]
                break
            except sqlite3.OperationalError as e:
                # Sort orders only the app has (Plex). quick_check does not test
                # index order, so a stand-in is enough to let it run.
                missing = str(e).partition("no such collation sequence: ")[2]
                if not missing:
                    raise
                db.create_collation(missing, lambda a, b: (a > b) - (a < b))
        if result != "ok":
            return f"{table}: {result}"
    return "ok"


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
            source = sqlite3.connect(src, timeout=5)
            copy = sqlite3.connect(dst)
            try:
                # backup() retries forever on a locked database; this read does not.
                source.execute("SELECT count(*) FROM sqlite_master").fetchone()
                source.backup(copy)
            except sqlite3.OperationalError as e:
                if "locked" not in str(e):
                    raise
                copy.close()
                copy_locked(src, dst)
                copy = sqlite3.connect(dst)
            finally:
                source.close()
            copy.execute("PRAGMA journal_mode=DELETE")
            result = check(copy)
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
