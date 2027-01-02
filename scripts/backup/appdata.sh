#!/usr/bin/env bash
# Back up /opt/appdata and this repo's .env files to the NAS without stopping apps.
#
# SQLite databases are copied with SQLite's online backup, checked, and stored in
# place of the live files. Every running Postgres or MariaDB container is dumped to
# dumps/<container>.sql.zst in the archive, in place of its raw data files.
#
# If a database cannot be dumped, the rest is still backed up, no old backup is
# removed, and the script exits with an error.
#
# Output: $BACKUP_ROOT/<hostname>/<date>_<time>.tar.zst (newest $KEEP are kept)
set -euo pipefail
umask 077

APPDATA=${APPDATA:-/opt/appdata} # only changed for testing
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
NAS_MOUNT=${NAS_MOUNT:-/docker}
BACKUP_ROOT=${BACKUP_ROOT:-$NAS_MOUNT/backup/appdata}
KEEP=${KEEP:-7}

die() { echo "ERROR: $*" >&2; exit 1; }

exec 9>/run/lock/appdata-backup.lock
flock -n 9 || die "another backup is running"

for c in python3 tar zstd; do command -v "$c" >/dev/null || die "$c is not installed"; done
[[ $KEEP =~ ^[1-9][0-9]*$ ]] || die "KEEP must be a positive number"
[[ $(basename "$APPDATA") == appdata ]] || die "APPDATA must be a folder named appdata"
[[ -d $APPDATA ]] || { echo "No $APPDATA on this host, nothing to do"; exit 0; }

# Never write to the local disk because the NAS is missing.
ls "$NAS_MOUNT" >/dev/null || die "$NAS_MOUNT is not reachable"
findmnt -n -t nfs,nfs4,cifs "$NAS_MOUNT" >/dev/null || die "$NAS_MOUNT is not a network mount"
case "$(realpath -m "$BACKUP_ROOT")/" in
    "$(realpath "$NAS_MOUNT")"/*) ;;
    *) die "$BACKUP_ROOT is not inside $NAS_MOUNT" ;;
esac

dest=$BACKUP_ROOT/$(hostname)
mkdir -p "$dest"
chmod 700 "$BACKUP_ROOT" "$dest" # the NAS ignores umask
stage=$(mktemp -d /var/tmp/appdata-backup.XXXXXX)
out=$dest/$(date +%F_%H%M%S).tar.zst
trap 'rm -rf "$stage"; rm -f "$out.partial"' EXIT

failed=0
fail() { echo "ERROR: $*" >&2; failed=1; }

# Host folder behind a container's path, or nothing if it is not a mount.
host_path() {
    docker inspect --format '{{range .Mounts}}{{.Destination}}{{"\t"}}{{.Source}}{{"\n"}}{{end}}' "$1" |
        awk -F'\t' -v p="$2" '$1 != "" && index(p "/", $1 "/") == 1 && length($1) > n {
            n = length($1); r = $2 substr(p, n + 1) } END { print r }'
}

# True if /var/tmp has room for a dump of this raw data folder.
has_space() {
    local raw=$1 need free
    [[ -n $raw && -d $raw ]] || return 0
    need=$(du -s --block-size=1 "$raw" | cut -f1)
    free=$(df --output=avail --block-size=1 "$stage" | tail -1)
    ((free > need))
}

# Keep a dump only if it has its closing line, then leave out the raw data folder.
finish_dump() {
    local name=$1 file=$2 raw=$3 closing=$4
    if ! zstd -dcq "$file" | tail -n 10 | grep -q -- "$closing"; then
        rm -f "$file"; fail "$name: dump is incomplete"; return
    fi
    echo "database dump ok: $name ($(du -h "$file" | cut -f1))"
    if [[ -n $raw ]]; then realpath "$raw" >>"$stage/rawdata"; fi
}

dump_postgres() {
    local id=$1 name=$2 datadir raw file
    file=$stage/dumps/$name.sql.zst
    # Ask Postgres itself: some images (Immich) do not run from the folder in $PGDATA.
    # shellcheck disable=SC2016 # expanded inside the container
    datadir=$(docker exec "$id" sh -c 'dir=$(PGPASSWORD=$POSTGRES_PASSWORD psql -X --no-password -U "${POSTGRES_USER:-postgres}" -d postgres -Atc "SHOW data_directory") &&
        cd "$dir" && test -f PG_VERSION && pwd -P') ||
        { fail "$name: no Postgres data folder found"; return; }
    raw=$(host_path "$id" "$datadir")
    has_space "$raw" || { fail "$name: not enough free space in /var/tmp for a dump"; return; }
    # shellcheck disable=SC2016 # expanded inside the container
    if ! docker exec "$id" sh -c 'PGPASSWORD=$POSTGRES_PASSWORD exec pg_dumpall --clean --if-exists --no-password -U "${POSTGRES_USER:-postgres}"' |
        zstd -q -T0 -o "$file"; then
        rm -f "$file"; fail "$name: dump failed"; return
    fi
    # pg_dumpall only writes this line when it got to the end.
    finish_dump "$name" "$file" "$raw" 'PostgreSQL database cluster dump complete'
}

# Socket of a MariaDB server that runs inside the container, or an error.
mariadb_socket() {
    # shellcheck disable=SC2016 # expanded inside the container
    docker exec "$1" sh -c 'command -v mariadb-dump >/dev/null || exit 1
        for s in /app/data/run/mariadb.sock /run/mysqld/mysqld.sock; do # Uptime Kuma, official image
            if test -S "$s"; then echo "$s"; exit; fi
        done; exit 1' 2>/dev/null
}

# The server's own system databases are left out: a new server creates them.
dump_mariadb() {
    local id=$1 name=$2 socket=$3 datadir raw file
    # shellcheck disable=SC2016 # expanded inside the container
    local login='export MYSQL_PWD="${MARIADB_ROOT_PASSWORD:-$MYSQL_ROOT_PASSWORD}"; '
    file=$stage/dumps/$name.sql.zst
    # shellcheck disable=SC2016
    datadir=$(docker exec "$id" sh -c "$login"'mariadb --user=root --socket="$1" -NBe "SELECT @@datadir"' _ "$socket") && [[ $datadir == /* ]] ||
        { fail "$name: no MariaDB data folder found"; return; }
    raw=$(host_path "$id" "${datadir%/}")
    has_space "$raw" || { fail "$name: not enough free space in /var/tmp for a dump"; return; }
    # shellcheck disable=SC2016
    if ! docker exec "$id" sh -c "$login"'dbs=$(mariadb --user=root --socket="$1" -NBe "SELECT schema_name FROM information_schema.schemata
            WHERE schema_name NOT IN (\"information_schema\", \"performance_schema\", \"mysql\", \"sys\")") && test -n "$dbs" &&
        exec mariadb-dump --user=root --socket="$1" --single-transaction --quick --routines --events --add-drop-database --databases $dbs' _ "$socket" |
        zstd -q -T0 -o "$file"; then
        rm -f "$file"; fail "$name: dump failed"; return
    fi
    finish_dump "$name" "$file" "$raw" '^-- Dump completed on '
}

mkdir "$stage/dumps"
: >"$stage/rawdata" # raw data folders that are replaced by a dump
containers=$(docker ps --format '{{.ID}} {{.Names}}') || fail "cannot list Docker containers"
while read -r id name; do
    [[ -n $id ]] || continue
    if docker exec "$id" sh -c 'test -n "$PGDATA" && command -v pg_dumpall' >/dev/null 2>&1; then
        dump_postgres "$id" "$name"
    elif socket=$(mariadb_socket "$id"); then
        dump_mariadb "$id" "$name" "$socket"
    fi
done <<<"$containers"

# A data folder in use without a dump would be copied in a broken state.
while IFS= read -r pid; do
    dir=$(realpath "$(dirname "$pid")")
    grep -qxF -- "$dir" "$stage/rawdata" || fail "$dir looks like a running Postgres without a dump"
done < <(find "$APPDATA" -name postmaster.pid)
while IFS= read -r ibdata; do
    dir=$(realpath "$(dirname "$ibdata")")
    grep -qxF -- "$dir" "$stage/rawdata" || echo "WARNING: $dir is MariaDB/MySQL data without a dump, its copy may be broken" >&2
done < <(find "$APPDATA" -name ibdata1)

# Leave out the contents of dumped data folders but keep the folders themselves.
appdata_real=$(realpath "$APPDATA")
while IFS= read -r dir; do
    [[ $dir == "$appdata_real"/* ]] || continue
    printf 'appdata/%s/*\n' "$(sed 's/[][*?\\]/\\&/g' <<<"${dir#"$appdata_real"/}")"
done <"$stage/rawdata" >"$stage/exclude-contents"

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

(cd "$stage" && find dumps -type f) >>"$stage/list"
# Files that are not in Git: .env, and compose.yml of apps kept out of the repo (the repo only uses compose.yaml).
env_dirs=(scripts deployments)
[[ ! -d $REPO/services ]] || env_dirs+=(services)
(cd "$REPO" && find "${env_dirs[@]}" \( -name .env -o -name compose.yml \) -type f) >"$stage/envs"

# tar exits 1 when a file (such as a log) changes while it is read: acceptable.
rc=0
tar --create --file="$out.partial" --zstd --numeric-owner --warning=no-file-changed \
    --transform='s,^sqlite/appdata,appdata,' \
    --anchored --no-wildcards --exclude-from="$stage/exclude" \
    --wildcards --exclude-from="$stage/exclude-contents" \
    -C "$(dirname "$APPDATA")" "$(basename "$APPDATA")" \
    --no-recursion -C "$stage" --files-from="$stage/list" \
    -C "$REPO" --files-from="$stage/envs" || rc=$?
((rc <= 1)) || die "tar failed with exit code $rc"

tar --list --file="$out.partial" --zstd >/dev/null || die "the archive is not readable"
chmod 600 "$out.partial"
mv "$out.partial" "$out"
echo "saved $out ($(du -h "$out" | cut -f1))"

((failed == 0)) || die "backup saved, but incomplete: see the errors above. No old backups were removed"

find "$dest" -maxdepth 1 -type f -name '????-??-??_??????.tar.zst' | sort -r | tail -n "+$((KEEP + 1))" |
    while IFS= read -r old; do rm -- "$old" && echo "removed $old"; done
