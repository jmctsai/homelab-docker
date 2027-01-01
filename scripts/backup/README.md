# Appdata backup

Backs up `/opt/appdata` and this repo's `.env` files to `/docker/backup/appdata/<hostname>/` on the NAS.
Apps keep running. The newest 7 backups are kept.

Needs root, `python3`, `zstd`, and `/docker` mounted from the NAS. Each host needs a unique hostname.

```sh
~/homelab-docker/scripts/backup/appdata.sh
```

**Not covered:** data outside `/opt/appdata`, and Postgres or MariaDB databases. The script warns when it
finds one of those databases in `/opt/appdata`. Back them up with `pg_dump` or `mariadb-dump`.

## Restore one app

Stop the app, move its current data aside, extract its folder, then start it again:

```sh
cd ~/homelab-docker/services/core/tautulli && docker compose down
mv /opt/appdata/tautulli /opt/appdata/tautulli.old
tar --zstd --numeric-owner -xpf /docker/backup/appdata/<hostname>/<backup>.tar.zst -C /opt appdata/tautulli
docker compose up -d
```

`.env` files are stored in the archive under their path in this repo, such as `services/core/homepage/.env`.
